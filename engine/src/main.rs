use std::{
    io::{self, BufRead, BufReader, Read, Write},
    path::Path,
    process::{Child, ChildStdout, Command, Stdio},
};
use studio_engine::*;
struct Fluid {
    worker: Child,
    output: BufReader<ChildStdout>,
}
impl Recognizer for Fluid {
    fn decode(&mut self, audio: &[f32]) -> Result<Vec<Word>> {
        let input = self.worker.stdin.as_mut().unwrap();
        input.write_all(&(audio.len() as u32).to_le_bytes())?;
        input.write_all(
            &audio
                .iter()
                .flat_map(|s| s.to_le_bytes())
                .collect::<Vec<_>>(),
        )?;
        let mut line = String::new();
        loop {
            line.clear();
            if self.output.read_line(&mut line)? == 0 {
                return Err("FluidReference exited".into());
            }
            if let Some(json) = line.strip_prefix("WORDS ") {
                return Ok(serde_json::from_str(json)?);
            }
        }
    }
}
fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    match args.next().as_deref() {
        Some("check") => {
            for path in args {
                let dir = Path::new(&path);
                let session = Session::load(dir)?;
                if !dir.join(&session.audio_name).is_file()
                    || !dir.join(&session.subtitle_name).is_file()
                {
                    return Err("missing artifact".into());
                }
                println!("{} captions", session.captions.len());
            }
        }
        Some("reference") => {
            let mut worker = Command::new(args.next().ok_or("expected FluidReference executable")?)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()?;
            let output = BufReader::new(worker.stdout.take().unwrap());
            let mut engine = Engine::new(
                Fluid { worker, output },
                "FluidAudio v3".into(),
                Domain::default(),
            )?;
            // Warm both benchmark backends before starting the window clock.
            engine.model.decode(&[0.; WINDOW])?;
            let mut input = io::stdin().lock();
            loop {
                let mut bytes = Vec::with_capacity(WINDOW * 4);
                (&mut input)
                    .take((WINDOW * 4) as u64)
                    .read_to_end(&mut bytes)?;
                if bytes.is_empty() {
                    break;
                }
                if bytes.len() % 4 != 0 {
                    return Err("truncated Float32 PCM".into());
                }
                let audio = bytes
                    .chunks_exact(4)
                    .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
                    .collect::<Vec<_>>();
                engine.push(&audio, None)?;
            }
            drop(engine.model.worker.stdin.take());
            if !engine.model.worker.wait()?.success() || engine.metrics.windows == 0 {
                return Err("reference run failed".into());
            }
            eprintln!("{}", serde_json::to_string(&engine.metrics)?);
            println!("{}", serde_json::to_string(&engine.session)?);
        }
        _ => {
            return Err(
                "check SESSION_DIR... | reference FLUID_EXECUTABLE < mono-16khz.f32le".into(),
            )
        }
    }
    Ok(())
}
