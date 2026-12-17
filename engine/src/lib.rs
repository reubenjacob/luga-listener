pub mod audio;
use serde::{Deserialize, Serialize};
use std::{fs, path::Path, time::Instant};
pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
pub const RATE: usize = 16000;
pub const WINDOW: usize = RATE * 4;
pub const MAX_WINDOW: usize = RATE * 24;
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Word {
    pub word: String,
    pub start_time: f64,
    pub end_time: f64,
}
#[derive(Debug, Serialize, Deserialize)]
pub struct Caption {
    pub index: usize,
    pub start: f64,
    pub end: f64,
    pub text: String,
    #[serde(default)]
    pub words: Vec<Word>,
}
#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub id: String,
    pub title: String,
    pub created_at: String,
    pub audio_name: String,
    pub subtitle_name: String,
    pub captions: Vec<Caption>,
}
#[derive(Default, Deserialize)]
pub struct Domain {
    #[serde(default)]
    pub aliases: std::collections::BTreeMap<String, String>,
    #[serde(default)]
    pub parents: std::collections::BTreeMap<String, String>,
}
impl Domain {
    pub fn normalize(&self, word: &mut Word) {
        let key = word
            .word
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_lowercase();
        if let Some(term) = self.aliases.get(&key) {
            let original = word.word.trim_matches(|c: char| !c.is_alphanumeric());
            if !original.is_empty() {
                word.word = word.word.replacen(original, term, 1)
            }
        }
    }
    pub fn concepts(&self, words: &[Word]) -> String {
        let mut all = std::collections::BTreeSet::new();
        for w in words {
            let mut name = w.word.trim_matches(|c: char| !c.is_alphanumeric());
            while let Some(parent) = self.parents.get(name) {
                if !all.insert(parent.as_str()) {
                    break;
                }
                name = parent;
            }
        }
        all.into_iter().collect::<Vec<_>>().join(" ")
    }
}
fn stamp(s: f64) -> String {
    let m = (s * 1000.).round() as u64;
    format!(
        "{:02}:{:02}:{:02},{:03}",
        m / 3600000,
        m / 60000 % 60,
        m / 1000 % 60,
        m % 1000
    )
}
impl Session {
    pub fn new(title: String) -> Result<Self> {
        let mut b = [0u8; 16];
        getrandom::fill(&mut b).map_err(|e| e.to_string())?;
        b[6] = (b[6] & 15) | 64;
        b[8] = (b[8] & 63) | 128;
        let h = format!("{:032X}", u128::from_be_bytes(b));
        let id = format!(
            "{}-{}-{}-{}-{}",
            &h[..8],
            &h[8..12],
            &h[12..16],
            &h[16..20],
            &h[20..]
        );
        let created_at = time::OffsetDateTime::now_utc()
            .replace_nanosecond(0)?
            .format(&time::format_description::well_known::Rfc3339)?;
        Ok(Self {
            id,
            title,
            created_at,
            audio_name: "audio.wav".into(),
            subtitle_name: "subtitles.srt".into(),
            captions: vec![],
        })
    }
    pub fn load(folder: &Path) -> Result<Self> {
        let s: Self = serde_json::from_slice(&fs::read(folder.join("session.json"))?)?;
        if folder.file_name().and_then(|v| v.to_str()) != Some(&s.id)
            || Path::new(&s.audio_name).file_name() != Some(s.audio_name.as_ref())
        {
            return Err("invalid session path".into());
        }
        Ok(s)
    }
    // Keep subtitle cues readable even when recognition uses a long context.
    pub fn split_captions(&mut self) {
        let mut output = Vec::new();
        for cue in self.captions.drain(..) {
            if cue.words.is_empty() {
                output.push(Caption {
                    index: output.len() + 1,
                    ..cue
                });
                continue;
            }
            let mut start = 0;
            for i in 1..=cue.words.len() {
                if i == cue.words.len()
                    || i - start >= 10
                    || cue.words[i].start_time - cue.words[start].start_time >= 4.
                    || cue.words[i].start_time - cue.words[i - 1].end_time > 0.65
                {
                    let words = cue.words[start..i].to_vec();
                    output.push(Caption {
                        index: output.len() + 1,
                        start: words[0].start_time,
                        end: words.last().unwrap().end_time,
                        text: words
                            .iter()
                            .map(|w| w.word.as_str())
                            .collect::<Vec<_>>()
                            .join(" "),
                        words,
                    });
                    start = i;
                }
            }
        }
        self.captions = output;
    }
    pub fn save_new(&self, folder: &Path) -> Result<()> {
        let srt = self
            .captions
            .iter()
            .map(|c| {
                format!(
                    "{}\n{} --> {}\n{}\n",
                    c.index,
                    stamp(c.start),
                    stamp(c.end),
                    c.text
                )
            })
            .collect::<Vec<_>>()
            .join("\n");
        fs::write(folder.join("subtitles.srt"), srt)?;
        fs::write(folder.join("session.tmp"), serde_json::to_vec_pretty(self)?)?;
        fs::rename(folder.join("session.tmp"), folder.join("session.json"))?;
        Ok(())
    }
}

pub trait Recognizer {
    fn decode(&mut self, audio: &[f32]) -> Result<Vec<Word>>;
}
pub fn tokens(
    text: &str,
    pieces: &[String],
    starts: &[f32],
    durations: &[f32],
    seconds: f64,
) -> Vec<Word> {
    if text.trim().is_empty() {
        return vec![];
    }
    if pieces.is_empty() || starts.len() != pieces.len() {
        return vec![Word {
            word: text.trim().into(),
            start_time: 0.,
            end_time: seconds,
        }];
    }
    let mut words: Vec<Word> = vec![];
    for (i, piece) in pieces.iter().enumerate() {
        let start = starts[i] as f64;
        let end = durations
            .get(i)
            .map(|d| start + *d as f64)
            .or_else(|| starts.get(i + 1).map(|s| *s as f64))
            .unwrap_or(seconds);
        let part = piece.trim_start_matches(['▁', ' ']);
        if piece.len() != part.len() || words.is_empty() {
            words.push(Word {
                word: String::new(),
                start_time: start,
                end_time: end,
            })
        }
        let w = words.last_mut().unwrap();
        w.word.push_str(part);
        w.end_time = end;
    }
    words.retain(|w| !w.word.is_empty());
    words
}
#[derive(Default, Serialize)]
pub struct Metrics {
    pub audio_seconds: f64,
    pub inference_seconds: f64,
    pub first_word_seconds: Option<f64>,
    pub mean_word_delay_seconds: f64,
    pub words: usize,
    pub windows: usize,
}
pub struct Engine<R> {
    pub model: R,
    pub session: Session,
    pub metrics: Metrics,
    pub domain: Domain,
    samples: u64,
}
impl<R: Recognizer> Engine<R> {
    pub fn new(model: R, title: String, domain: Domain) -> Result<Self> {
        Ok(Self {
            model,
            session: Session::new(title)?,
            metrics: Metrics::default(),
            domain,
            samples: 0,
        })
    }
    // For files, measure delay against the end of each available window.
    pub fn push(&mut self, audio: &[f32], live_start: Option<Instant>) -> Result<Option<&Caption>> {
        if audio.is_empty() || audio.len() > MAX_WINDOW {
            return Err("invalid window length".into());
        }
        let t = Instant::now();
        let mut words = self.model.decode(audio)?;
        let elapsed = t.elapsed().as_secs_f64();
        let m = &mut self.metrics;
        let offset = m.audio_seconds;
        self.samples += audio.len() as u64;
        m.audio_seconds = self.samples as f64 / RATE as f64;
        m.windows += 1;
        m.inference_seconds += elapsed;
        let now = live_start
            .map(|s| s.elapsed().as_secs_f64())
            .unwrap_or(m.audio_seconds + elapsed);
        let mut last = offset;
        words.retain_mut(|w| {
            if w.word.trim().is_empty() || !w.start_time.is_finite() || !w.end_time.is_finite() {
                return false;
            }
            w.start_time = (offset + w.start_time).max(last);
            w.end_time = (offset + w.end_time)
                .max(w.start_time + 0.001)
                .min(m.audio_seconds);
            if w.start_time >= w.end_time {
                return false;
            }
            last = w.start_time;
            self.domain.normalize(w);
            m.first_word_seconds.get_or_insert(now);
            m.words += 1;
            m.mean_word_delay_seconds +=
                ((now - w.end_time).max(0.) - m.mean_word_delay_seconds) / m.words as f64;
            true
        });
        if words.is_empty() {
            return Ok(None);
        }
        let captions = &mut self.session.captions;
        captions.push(Caption {
            index: captions.len() + 1,
            start: words[0].start_time,
            end: words.iter().map(|w| w.end_time).fold(0., f64::max),
            text: words
                .iter()
                .map(|w| w.word.as_str())
                .collect::<Vec<_>>()
                .join(" "),
            words,
        });
        Ok(captions.last())
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    struct Fake;
    impl Recognizer for Fake {
        fn decode(&mut self, _: &[f32]) -> Result<Vec<Word>> {
            Ok(tokens(
                "Rust!",
                &["▁Ru".into(), "st!".into()],
                &[0., 0.1],
                &[],
                4.,
            ))
        }
    }
    #[test]
    fn hour() {
        let mut e = Engine::new(Fake, "test".into(), Domain::default()).unwrap();
        let buf = vec![0.; WINDOW];
        for _ in 0..900 {
            e.push(&buf, None).unwrap();
        }
        assert_eq!(e.metrics.audio_seconds, 3600.);
        let c = e.push(&buf[..8000], None).unwrap().unwrap();
        assert_eq!((c.start, c.end), (3600., 3600.5));
        assert_eq!(c.text, "Rust!");
        assert_eq!(stamp(c.end), "01:00:00,500");
    }
    #[test]
    fn domain() {
        let d:Domain=serde_json::from_str(r#"{"aliases":{"rust":"RustLang"},"parents":{"RustLang":"Language","Language":"RustLang"}}"#).unwrap();
        let mut e = Engine::new(Fake, "test".into(), d).unwrap();
        e.push(&[0.; 5000], None).unwrap();
        let c = &e.session.captions[0];
        assert_eq!(c.text, "RustLang!");
        assert_eq!(e.domain.concepts(&c.words), "Language RustLang");
    }
    #[test]
    fn session_roundtrip() {
        let s = Session::new("test".into()).unwrap();
        let dir = std::env::temp_dir().join(&s.id);
        fs::create_dir(&dir).unwrap();
        s.save_new(&dir).unwrap();
        assert_eq!(Session::load(&dir).unwrap().id, s.id);
        fs::remove_dir_all(dir).unwrap();
    }
}
