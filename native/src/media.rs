use std::{path::Path, process::Command};
use studio_engine::Result;

fn tool(name: &str) -> Command {
    #[cfg(target_os = "macos")]
    for bin in ["/opt/homebrew/bin", "/usr/local/bin"] {
        let path = Path::new(bin).join(name);
        if path.is_file() {
            return Command::new(path);
        }
    }
    Command::new(name)
}

pub fn duration(path: &str) -> Result<f64> {
    if let Ok(wav) = hound::WavReader::open(path) {
        return Ok(wav.duration() as f64 / wav.spec().sample_rate as f64);
    }
    let out = tool("ffprobe")
        .args([
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "csv=p=0",
            "-i",
            path,
        ])
        .output()?;
    Ok(std::str::from_utf8(&out.stdout)?.trim().parse()?)
}

// Keep legacy sessions read-only. A converted playback file lives only as long as its player.
pub fn convert(path: &str, import: bool) -> Result<Option<tempfile::NamedTempFile>> {
    if let Ok(wav) = hound::WavReader::open(path) {
        let s = wav.spec();
        if s.bits_per_sample == 16 && (!import || (s.sample_rate == 16000 && s.channels == 1)) {
            return Ok(None);
        }
    }
    let file = tempfile::Builder::new().suffix(".wav").tempfile()?;
    let mut cmd = tool("ffmpeg");
    cmd.args([
        "-nostdin",
        "-v",
        "error",
        "-y",
        "-protocol_whitelist",
        "file,pipe",
        "-i",
        path,
        "-vn",
    ]);
    if import {
        cmd.args(["-ac", "1", "-ar", "16000"]);
    }
    let result = cmd
        .args(["-c:a", "pcm_s16le"])
        .arg(file.path())
        .output()
        .map_err(|e| format!("FFmpeg required for this format: {e}"))?;
    if !result.status.success() {
        return Err(String::from_utf8_lossy(&result.stderr).into_owned().into());
    }
    Ok(Some(file))
}

#[derive(Default)]
pub struct Controls {
    pub paused: bool,
    pub seek: Option<f64>,
    pub speed: Option<f32>,
}
pub static PLAYER: std::sync::Mutex<Controls> = std::sync::Mutex::new(Controls {
    paused: false,
    seek: None,
    speed: None,
});

#[cfg(feature = "desktop")]
pub fn listen(
    path: String,
    start: f64,
    speed: f32,
    stop: &std::sync::atomic::AtomicBool,
    mut tick: impl FnMut(f64) -> bool,
) -> Result<()> {
    use rodio::Source;
    use std::sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    };
    use std::time::Duration;
    let temp = convert(&path, false)?;
    let audio = temp.as_ref().map(|t| t.path()).unwrap_or(Path::new(&path));
    let (_stream, handle) = rodio::OutputStream::try_default()?;
    // Apply speed before the mixer chooses its sample-rate converter. Rebuild
    // only the source on rate changes and keep the output stream open.
    let open = |at: f64, rate: f32, paused: bool| -> Result<_> {
        let sink = rodio::Sink::try_new(&handle)?;
        if paused {
            sink.pause();
        }
        let mut source = rodio::Decoder::new(std::io::BufReader::new(std::fs::File::open(audio)?))?
            .track_position();
        if at > 0. {
            source
                .try_seek(Duration::from_secs_f64(at))
                .map_err(|e| e.to_string())?;
        }
        let pos = Arc::new(AtomicU64::new(at.to_bits()));
        let clock = pos.clone();
        sink.append(
            source
                .periodic_access(Duration::from_millis(15), move |src| {
                    clock.store(src.get_pos().as_secs_f64().to_bits(), Ordering::Relaxed);
                })
                .speed(rate),
        );
        Ok((sink, pos))
    };
    let mut speed = speed;
    let (mut sink, mut pos) = open(start, speed, false)?;
    while !sink.empty() && !stop.load(Ordering::Acquire) {
        let (paused, seek, rate) = {
            let mut c = PLAYER.lock().unwrap();
            (c.paused, c.seek.take(), c.speed.take())
        };
        if rate.is_some() || seek.is_some() {
            speed = rate.unwrap_or(speed);
            let at = seek.unwrap_or_else(|| f64::from_bits(pos.load(Ordering::Relaxed)));
            sink.stop();
            (sink, pos) = open(at, speed, paused)?;
        }
        if paused {
            sink.pause()
        } else {
            sink.play()
        }
        if !tick(f64::from_bits(pos.load(Ordering::Relaxed))) {
            break;
        }
        std::thread::sleep(Duration::from_millis(if paused { 80 } else { 35 }));
    }
    Ok(())
}

// Bound waveform analysis to 512 short samples, even for multi-hour recordings.
pub fn waveform(path: &str) -> Result<Vec<f32>> {
    let converted = convert(path, false)?;
    let file = converted
        .as_ref()
        .map(|t| t.path())
        .unwrap_or(Path::new(path));
    let mut reader = hound::WavReader::open(file)?;
    let frames = reader.duration();
    let channels = reader.spec().channels as usize;
    let mut peaks = Vec::with_capacity(512);
    for i in 0..512u64 {
        let begin = (i * frames as u64 / 512) as u32;
        let end = ((i + 1) * frames as u64 / 512) as u32;
        reader.seek(begin)?;
        let mut peak = 0u16;
        for sample in reader
            .samples::<i16>()
            .take((end - begin).min(512) as usize * channels)
        {
            peak = peak.max(sample?.unsigned_abs());
        }
        peaks.push((peak as f32 / 32768.).sqrt());
    }
    Ok(peaks)
}
