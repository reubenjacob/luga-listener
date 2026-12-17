#[cfg(feature = "desktop")]
use crate::frb_generated::StreamSink;
use crate::{capture, library, media, model::LocalModel};
use std::{
    fs,
    path::Path,
    sync::atomic::{AtomicBool, Ordering},
    time::Instant,
};
use studio_engine::{
    Domain, Engine, Recognizer, Result as EngineResult, Session, MAX_WINDOW, RATE, WINDOW,
};

static BUSY: AtomicBool = AtomicBool::new(false);
static STOP: AtomicBool = AtomicBool::new(false);
struct Guard;
impl Drop for Guard {
    fn drop(&mut self) {
        BUSY.store(false, Ordering::Release)
    }
}
fn begin() -> EngineResult<Guard> {
    if BUSY.swap(true, Ordering::AcqRel) {
        return Err("Audio already active".into());
    }
    STOP.store(false, Ordering::Release);
    Ok(Guard)
}
pub fn stop() {
    STOP.store(true, Ordering::Release)
}
pub fn devices() -> Result<Vec<String>, String> {
    capture::devices().map_err(|e| e.to_string())
}
pub fn prepare(model: String, language: Option<String>) -> Result<(), String> {
    LocalModel::open(Path::new(&model), language.as_deref().unwrap_or("auto"))
        .and_then(|mut model| model.decode(&[0.; RATE / 2]).map(|_| ()))
        .map_err(|e| e.to_string())
}
pub fn pick_audio() -> Option<String> {
    rfd::FileDialog::new()
        .add_filter(
            "Audio",
            &[
                "wav", "mp3", "m4a", "aac", "aiff", "aif", "flac", "ogg", "opus", "caf", "wma",
                "webm",
            ],
        )
        .pick_file()
        .map(|p| p.to_string_lossy().into_owned())
}
pub fn pick_model() -> Option<String> {
    rfd::FileDialog::new()
        .pick_folder()
        .map(|p| p.to_string_lossy().into_owned())
}
pub fn export_srt(path: String) -> Result<bool, String> {
    let Some(dest) = rfd::FileDialog::new()
        .add_filter("Subtitles", &["srt"])
        .set_file_name("subtitles.srt")
        .save_file()
    else {
        return Ok(false);
    };
    let source = Path::new(&path).with_file_name("subtitles.srt");
    if dest.exists() && dest.canonicalize().ok() == source.canonicalize().ok() {
        return Ok(true);
    }
    let data = fs::read(source).map_err(|e| e.to_string())?;
    fs::write(dest, data).map_err(|e| e.to_string())?;
    Ok(true)
}
pub fn delete_recording(root: String, path: String, keep_text: bool) -> Result<(), String> {
    let _guard = begin().map_err(|e| e.to_string())?;
    library::move_to_trash(Path::new(&root), Path::new(&path), keep_text).map_err(|e| e.to_string())
}
pub fn waveform(path: String) -> Result<Vec<f32>, String> {
    media::waveform(&path).map_err(|e| e.to_string())
}
pub fn duration(path: String) -> Result<f64, String> {
    media::duration(&path).map_err(|e| e.to_string())
}
pub struct Usage {
    pub cpu: f64,
    pub memory: f64,
}
pub fn usage() -> Option<Usage> {
    use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, System};
    static SYSTEM: std::sync::OnceLock<std::sync::Mutex<System>> = std::sync::OnceLock::new();
    let mut system = SYSTEM
        .get_or_init(|| std::sync::Mutex::new(System::new()))
        .lock()
        .ok()?;
    let pid = sysinfo::get_current_pid().ok()?;
    system.refresh_processes_specifics(
        ProcessesToUpdate::Some(&[pid]),
        true,
        ProcessRefreshKind::nothing().with_cpu().with_memory(),
    );
    let p = system.process(pid)?;
    Some(Usage {
        cpu: p.cpu_usage() as f64,
        memory: p.memory() as f64 / 1048576.,
    })
}
pub struct TimedWord {
    pub text: String,
    pub start: f64,
    pub end: f64,
}
pub struct Cue {
    pub words: Vec<TimedWord>,
    pub start: f64,
    pub end: f64,
    pub text: String,
}
pub struct Recording {
    pub has_audio: bool,
    pub created: String,
    pub title: String,
    pub path: String,
    pub cues: Vec<Cue>,
}
#[derive(Default)]
pub struct Update {
    pub draft: bool,
    pub inference: f64,
    pub latest: Option<f64>,
    pub average: Option<f64>,
    pub text: String,
    pub seconds: f64,
    pub delay: f64,
    pub error: String,
}
fn domain(root: &Path) -> EngineResult<Domain> {
    let file = root.join("domain.json");
    if !file.exists() {
        return Ok(Domain::default());
    }
    Ok(serde_json::from_slice(&fs::read(file)?)?)
}
fn recording(root: &Path, s: Session) -> Recording {
    Recording {
        has_audio: root.join(&s.id).join(&s.audio_name).is_file(),
        title: s.title,
        created: s.created_at,
        path: root
            .join(s.id)
            .join(s.audio_name)
            .to_string_lossy()
            .into_owned(),
        cues: s
            .captions
            .into_iter()
            .map(|c| Cue {
                start: c.start,
                words: c
                    .words
                    .into_iter()
                    .map(|w| TimedWord {
                        text: w.word,
                        start: w.start_time,
                        end: w.end_time,
                    })
                    .collect(),
                end: c.end,
                text: c.text,
            })
            .collect(),
    }
}
pub fn search(root: String, query: String) -> Result<Vec<Recording>, String> {
    let path = Path::new(&root);
    domain(path)
        .and_then(|d| library::search(path, &query, &d))
        .map(|sessions| sessions.into_iter().map(|s| recording(path, s)).collect())
        .map_err(|e| e.to_string())
}
fn file_input(path: &str, mut consume: impl FnMut(&[f32]) -> EngineResult<()>) -> EngineResult<()> {
    let mut reader = hound::WavReader::open(path)?;
    let spec = reader.spec();
    if spec.channels != 1 || spec.sample_rate != RATE as u32 || spec.bits_per_sample != 16 {
        return Err("Expected 16 kHz mono PCM16 WAV".into());
    }
    let mut block = Vec::with_capacity(320);
    for value in reader.samples::<i16>() {
        if STOP.load(Ordering::Acquire) {
            break;
        }
        block.push(value? as f32 / 32768.);
        if block.len() == 320 {
            consume(&block)?;
            block.clear()
        }
    }
    consume(&block)
}
fn run(
    root: &Path,
    model: &Path,
    input: &str,
    device: &str,
    simulate: bool,
    language: &str,
    mut emit: impl FnMut(Update) -> bool,
) -> EngineResult<()> {
    let _guard = begin()?;
    let title = if input.is_empty() {
        "Microphone"
    } else {
        Path::new(input)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Import")
    };
    let temp = if input.is_empty() {
        None
    } else {
        media::convert(input, true)?
    };
    let mut engine = Engine::new(
        LocalModel::open(model, language)?,
        title.into(),
        domain(root)?,
    )?;
    if !input.is_empty() && !cfg!(feature = "desktop") {
        engine.model.decode(&[0.; WINDOW])?;
    }
    let dir = root.join(&engine.session.id);
    fs::create_dir_all(root)?;
    fs::create_dir(&dir)?;
    let mut writer = hound::WavWriter::create(
        dir.join(&engine.session.audio_name),
        hound::WavSpec {
            channels: 1,
            sample_rate: RATE as u32,
            bits_per_sample: 16,
            sample_format: hound::SampleFormat::Int,
        },
    )?;
    if temp.is_some() {
        let name = Path::new(input).file_name().ok_or("Invalid input")?;
        fs::copy(
            input,
            dir.join(format!("source-{}", name.to_string_lossy())),
        )?;
    }
    let start = (input.is_empty() || simulate).then(Instant::now);
    let omni = engine.model.omnilingual;
    let whisper = engine.model.whisper;
    let limit = if whisper {
        RATE * 6
    } else if !omni {
        WINDOW
    } else if start.is_some() {
        RATE * 8
    } else {
        MAX_WINDOW
    };
    let mut frontier = 0.;
    let mut delays = std::collections::VecDeque::new();
    let mut decode = |audio: &[f32], draft: bool| -> EngineResult<()> {
        let offset = engine.metrics.audio_seconds;
        let seconds = offset + audio.len() as f64 / RATE as f64;
        if simulate {
            std::thread::sleep(
                std::time::Duration::from_secs_f64(seconds)
                    .saturating_sub(start.unwrap().elapsed()),
            );
        }
        if draft
            && (STOP.load(Ordering::Acquire)
                || start.unwrap().elapsed().as_secs_f64() > seconds + 0.32)
        {
            return Ok(());
        }
        let began = Instant::now();
        let words = if draft {
            let mut words = engine.model.decode(audio)?;
            for word in &mut words {
                engine.domain.normalize(word);
                word.end_time += offset;
            }
            words
        } else {
            engine
                .push(audio, start)?
                .map(|c| c.words.clone())
                .unwrap_or_default()
        };
        let inference = began.elapsed().as_secs_f64();
        let now = start
            .map(|s| s.elapsed().as_secs_f64())
            .unwrap_or(seconds + inference);
        for w in &words {
            if w.end_time > frontier && w.end_time <= now {
                delays.push_back(now - w.end_time);
                if delays.len() > 20 {
                    delays.pop_front();
                }
                frontier = w.end_time;
            }
        }
        let text = words
            .iter()
            .map(|w| w.word.as_str())
            .collect::<Vec<_>>()
            .join(" ");
        if !emit(Update {
            text,
            seconds,
            draft,
            inference,
            latest: delays.back().copied(),
            average: (!delays.is_empty()).then(|| delays.iter().sum::<f64>() / delays.len() as f64),
            delay: engine.metrics.mean_word_delay_seconds,
            error: String::new(),
        }) {
            stop()
        }
        Ok(())
    };
    let mut window = Vec::with_capacity(limit);
    let mut quiet = 0;
    let result = {
        let mut consume = |block: &[f32]| -> EngineResult<()> {
            for &v in block {
                writer.write_sample((v * 32768.) as i16)?;
                window.push(v);
                if omni || whisper {
                    if v.abs() < 0.005 {
                        quiet += 1;
                    } else {
                        quiet = 0;
                    }
                }
                // Prefer a pause once sufficient context has accumulated.
                if window.len() == limit
                    || ((omni || whisper) && window.len() >= limit / 2 && quiet >= RATE / 4)
                {
                    quiet = 0;
                    decode(&window, false)?;
                    window.clear()
                } else if !whisper && start.is_some() && window.len() % (RATE / 2) == 0 {
                    decode(&window, true)?;
                }
            }
            Ok(())
        };
        if input.is_empty() {
            capture::microphone(device, &STOP, &mut consume)
        } else {
            file_input(
                temp.as_ref()
                    .and_then(|t| t.path().to_str())
                    .unwrap_or(input),
                &mut consume,
            )
        }
    };
    writer.finalize()?;
    result?;
    if !window.is_empty() {
        decode(&window, false)?
    }
    if engine.metrics.windows == 0 {
        return Err("Empty audio".into());
    }
    fs::write(
        dir.join("metrics.json"),
        serde_json::to_vec_pretty(&engine.metrics)?,
    )?;
    if omni {
        engine.session.split_captions();
    }
    engine.session.save_new(&dir)?;
    eprintln!("{}", dir.display());
    Ok(())
}
#[cfg(feature = "desktop")]
pub fn transcribe(
    sink: StreamSink<Update>,
    root: String,
    model: String,
    input: String,
    device: String,
    language: Option<String>,
) {
    if let Err(e) = run(
        Path::new(&root),
        Path::new(&model),
        &input,
        &device,
        false,
        language.as_deref().unwrap_or("auto"),
        |u| sink.add(u).is_ok(),
    ) {
        let _ = sink.add(Update {
            text: String::new(),
            seconds: 0.,
            delay: 0.,
            error: e.to_string(),
            ..Default::default()
        });
    }
}
pub fn control(paused: bool, seek: Option<f64>, speed: Option<f32>) {
    let mut c = media::PLAYER.lock().unwrap();
    c.paused = paused;
    if let Some(v) = seek.filter(|v| v.is_finite() && (0.0..1e9).contains(v)) {
        c.seek = Some(v);
    }
    if let Some(v) = speed.filter(|v| (0.5..=2.).contains(v)) {
        c.speed = Some(v);
    }
}
#[cfg(feature = "desktop")]
pub fn play(sink: StreamSink<Update>, path: String, start: f64, speed: f32) {
    let result = (|| -> EngineResult<()> {
        let _guard = begin()?;
        *media::PLAYER.lock().unwrap() = Default::default();
        media::listen(path, start, speed, &STOP, |seconds| {
            sink.add(Update {
                seconds,
                ..Default::default()
            })
            .is_ok()
        })
    })();
    if let Err(e) = result {
        let _ = sink.add(Update {
            error: e.to_string(),
            ..Default::default()
        });
    }
}
pub fn command(args: Vec<String>) -> Result<(), String> {
    match args.as_slice() {
        [cmd] if cmd == "devices" => {
            for name in devices()? {
                println!("{name}");
            }
            Ok(())
        }
        [cmd, model, root, source] if cmd == "file" || cmd == "mic" || cmd == "preview" => {
            let (input, device) = if cmd == "mic" {
                ("", source.as_str())
            } else {
                (source.as_str(), "")
            };
            run(root.as_ref(), model.as_ref(), input, device, cmd=="preview", "auto", |u| {
                println!("{:.3}s + {:.3}s {} {}", u.seconds,u.inference,if u.draft {"draft"}else{"final"},u.text);
                true
            }).map_err(|e| e.to_string())
        }
        _ => Err("devices | file MODEL LIBRARY AUDIO | preview MODEL LIBRARY AUDIO | mic MODEL LIBRARY 'DEVICE' (empty for default, Enter stops)".into()),
    }
}
