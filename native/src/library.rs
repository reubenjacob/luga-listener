use rusqlite::{params, Connection};
use std::{fs, path::Path};
use studio_engine::*;
pub fn search(root: &Path, query: &str, domain: &Domain) -> Result<Vec<Session>> {
    fs::create_dir_all(root)?;
    let mut db = Connection::open(root.join("library.sqlite3"))?;
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY, created TEXT, body TEXT)",
    )?;
    let tx = db.transaction()?;
    tx.execute("DELETE FROM sessions", [])?;
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() {
            continue;
        }
        if let Ok(s) = Session::load(&entry.path()) {
            let mut body = s.title;
            for c in s.captions {
                body.push_str(&format!(" {} {}", c.text, domain.concepts(&c.words)))
            }
            tx.execute(
                "INSERT INTO sessions VALUES(?,?,?)",
                params![s.id, s.created_at, body.to_lowercase()],
            )?;
        }
    }
    tx.commit()?;
    let mut stmt =
        db.prepare("SELECT id FROM sessions WHERE instr(body,?)>0 ORDER BY created DESC")?;
    let mut result = vec![];
    for row in stmt.query_map([query.to_lowercase()], |r| r.get::<_, String>(0))? {
        result.push(Session::load(&root.join(row?))?);
    }
    Ok(result)
}

// Use a fresh manifest and only accept a direct, non-symlink session directory.
// Never derive a deletion target from arbitrary paths inside a manifest.
fn targets(root: &Path, audio: &Path, keep_text: bool) -> Result<Vec<std::path::PathBuf>> {
    let folder = audio.parent().ok_or("No session folder")?;
    if folder.parent() != Some(root) || !folder.symlink_metadata()?.is_dir() {
        return Err("Not a local session folder".into());
    }
    let session = Session::load(folder)?;
    if session.id.len() != 36
        || !session.id.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
        || folder.join(&session.audio_name) != audio
        || !session.audio_name.starts_with("audio.")
    {
        return Err("Recording does not match the selected session".into());
    }
    if !keep_text {
        return Ok(vec![folder.to_owned()]);
    }
    let mut files = vec![audio.to_owned()];
    for entry in fs::read_dir(folder)? {
        let entry = entry?;
        if entry.file_name().to_string_lossy().starts_with("source-") {
            files.push(entry.path());
        }
    }
    if !files
        .iter()
        .all(|p| p.symlink_metadata().is_ok_and(|m| m.is_file()))
    {
        return Err("Missing or invalid audio file".into());
    }
    Ok(files)
}

pub fn move_to_trash(root: &Path, audio: &Path, keep_text: bool) -> Result<()> {
    let files = targets(root, audio, keep_text)?;
    let trash = trash::TrashContext::new();
    #[cfg(target_os = "macos")]
    let trash = {
        use trash::macos::{DeleteMethod, TrashContextExtMacos};
        let mut context = trash;
        context.set_delete_method(DeleteMethod::NsFileManager);
        context
    };
    trash.delete_all(files)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn deletion_is_scoped_to_the_selected_session() -> Result<()> {
        let root = tempfile::tempdir()?;
        let session = Session::new("test".into())?;
        let dir = root.path().join(&session.id);
        fs::create_dir(&dir)?;
        session.save_new(&dir)?;
        let audio = dir.join("audio.wav");
        let source = dir.join("source-clip.mp3");
        fs::write(&audio, [])?;
        fs::write(&source, [])?;
        assert_eq!(
            targets(root.path(), &audio, true)?,
            vec![audio.clone(), source]
        );
        assert_eq!(targets(root.path(), &audio, false)?, vec![dir.clone()]);
        assert!(targets(root.path(), &dir.join("session.json"), false).is_err());
        assert!(targets(&dir, &audio, false).is_err());
        #[cfg(unix)]
        {
            let other = tempfile::tempdir()?;
            let link = other.path().join(&session.id);
            std::os::unix::fs::symlink(&dir, &link)?;
            assert!(targets(other.path(), &link.join("audio.wav"), false).is_err());
        }
        Ok(())
    }
}
