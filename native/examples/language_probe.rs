//! Isolated file-level feasibility probe. Does not modify Studio sessions.
use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig};
use std::{path::PathBuf, time::Instant};
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let dir = PathBuf::from(args.next().ok_or("expected model directory")?);
    let lang = args.next().ok_or("expected language code or auto")?;
    let file = |name: &str| Some(dir.join(name).to_string_lossy().into_owned());
    let mut cfg = OfflineRecognizerConfig::default();
    let m = &mut cfg.model_config;
    m.num_threads = 4;
    if dir.join("small-tokens.txt").is_file() {
        m.tokens = file("small-tokens.txt");
        m.whisper.encoder = file("small-encoder.int8.onnx");
        m.whisper.decoder = file("small-decoder.int8.onnx");
        m.whisper.language = if lang == "auto" { None } else { Some(lang) };
        m.whisper.task = Some("transcribe".into());
        m.whisper.tail_paddings = -1;
    } else {
        m.tokens = file("tokens.txt");
        m.omnilingual.model = file("model.int8.onnx");
    }
    let recognizer = OfflineRecognizer::create(&cfg).ok_or("model initialization failed")?;
    for path in args {
        let mut reader = hound::WavReader::open(&path)?;
        let spec = reader.spec();
        if (spec.sample_rate, spec.channels, spec.bits_per_sample) != (16000, 1, 16) {
            return Err("expected 16 kHz mono PCM16".into());
        }
        let pcm = reader
            .samples::<i16>()
            .map(|s| s.map(|x| x as f32 / 32768.))
            .collect::<Result<Vec<_>, _>>()?;
        let stream = recognizer.create_stream();
        // Indic scripts can require several byte-level tokens per character.
        stream.set_option("max_tokens_per_second", "32");
        stream.set_option("max_context_tokens", "440");
        stream.accept_waveform(16000, &pcm);
        let start = Instant::now();
        recognizer.decode(&stream);
        let r = stream.get_result().ok_or("missing result")?;
        println!(
            "{}",
            serde_json::json!({"file":path,"seconds":pcm.len() as f64/16000.,"decode":start.elapsed().as_secs_f64(),"text":r.text,"timestamps":r.timestamps.as_ref().map(Vec::len)})
        );
    }
    Ok(())
}
