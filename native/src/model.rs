use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig, OfflineTransducerModelConfig};
use std::path::Path;
use std::sync::{Arc, Mutex};
use studio_engine::*;
#[derive(Clone)]
pub struct LocalModel {
    recognizer: Arc<OfflineRecognizer>,
    pub omnilingual: bool,
    pub whisper: bool,
    language: String,
}
impl LocalModel {
    pub fn open(dir: &Path, language: &str) -> Result<Self> {
        static CACHE: Mutex<Option<(std::path::PathBuf, LocalModel)>> = Mutex::new(None);
        let mut cache = CACHE.lock().unwrap();
        if let Some((path, model)) = cache.as_ref() {
            if path == dir && model.language == language {
                return Ok(model.clone());
            }
        }
        let file = |name: &str| -> Result<Option<String>> {
            let path = dir.join(name);
            if !path.is_file() {
                return Err(format!("Missing {}", path.display()).into());
            }
            Ok(Some(
                path.to_str().ok_or("model path must be UTF-8")?.to_owned(),
            ))
        };
        let component = |name: &str| {
            let int8 = format!("{name}.int8.onnx");
            if dir.join(&int8).exists() {
                file(&int8)
            } else {
                file(&format!("{name}.onnx"))
            }
        };
        let mut cfg = OfflineRecognizerConfig::default();
        let config = &mut cfg.model_config;
        config.num_threads = 4;
        let omnilingual = dir.join("model.int8.onnx").is_file() || dir.join("model.onnx").is_file();
        let whisper_prefix = ["small.en", "small"]
            .into_iter()
            .find(|p| dir.join(format!("{p}-tokens.txt")).is_file());
        if let Some(prefix) = whisper_prefix {
            config.tokens = file(&format!("{prefix}-tokens.txt"))?;
            config.whisper.encoder = component(&format!("{prefix}-encoder"))?;
            config.whisper.decoder = component(&format!("{prefix}-decoder"))?;
            config.whisper.language = match (prefix, language) {
                ("small.en", _) => Some("en".into()),
                (_, "auto" | "") => None,
                (_, "en" | "hi" | "ta" | "ml") => Some(language.into()),
                _ => return Err("Unsupported Whisper language".into()),
            };
            config.whisper.task = Some("transcribe".into());
            config.whisper.tail_paddings = -1;
        } else {
            config.tokens = file("tokens.txt")?;
            if omnilingual {
                config.omnilingual.model = component("model")?;
            } else {
                let zip = dir.join("encoder-epoch-99-avg-1.int8.onnx").is_file()
                    || dir.join("encoder-epoch-99-avg-1.onnx").is_file();
                let part = |name: &str| {
                    if zip {
                        component(&format!("{name}-epoch-99-avg-1"))
                    } else {
                        component(name)
                    }
                };
                config.transducer = OfflineTransducerModelConfig {
                    encoder: part("encoder")?,
                    decoder: part("decoder")?,
                    joiner: part("joiner")?,
                };
                if !zip {
                    config.model_type = Some("nemo_transducer".into());
                }
            }
        }
        let model = Self {
            recognizer: Arc::new(
                OfflineRecognizer::create(&cfg).ok_or("Cannot initialize recognizer")?,
            ),
            omnilingual,
            whisper: whisper_prefix.is_some(),
            language: language.into(),
        };
        *cache = Some((dir.to_owned(), model.clone()));
        Ok(model)
    }
}
impl Recognizer for LocalModel {
    fn decode(&mut self, audio: &[f32]) -> Result<Vec<Word>> {
        if self.whisper && audio.iter().all(|v| v.abs() < 0.001) {
            return Ok(vec![]);
        }
        let stream = self.recognizer.create_stream();
        if self.whisper {
            stream.set_option("max_tokens_per_second", "24");
            stream.set_option("max_context_tokens", "192");
        }
        // The convolutional front end needs context even for a very short tail.
        let mut padded;
        let samples = if self.omnilingual && audio.len() < RATE / 2 {
            padded = audio.to_vec();
            padded.resize(RATE / 2, 0.);
            &padded[..]
        } else {
            audio
        };
        stream.accept_waveform(RATE as i32, samples);
        self.recognizer.decode(&stream);
        let r = stream.get_result().ok_or("No recognition result")?;
        if self.whisper {
            // These exports have no word alignment. Keep the decoded Unicode
            // string intact and use a single timed caption for this window.
            return Ok(tokens(
                &r.text,
                &[],
                &[],
                &[],
                audio.len() as f64 / RATE as f64,
            ));
        }
        if self.omnilingual {
            return Ok(ctc_words(
                &r.text,
                &r.tokens,
                r.timestamps.as_deref().unwrap_or_default(),
                audio.len() as f64 / RATE as f64,
            ));
        }
        Ok(tokens(
            &r.text,
            &r.tokens,
            r.timestamps.as_deref().unwrap_or_default(),
            r.durations.as_deref().unwrap_or_default(),
            audio.len() as f64 / RATE as f64,
        ))
    }
}

// Omnilingual emits a separate space token. Keep combining marks attached and
// place each word's start on its first character, not the preceding space.
fn ctc_words(text: &str, pieces: &[String], times: &[f32], seconds: f64) -> Vec<Word> {
    if times.len() != pieces.len() || pieces.is_empty() {
        return tokens(text, &[], &[], &[], seconds);
    }
    let mut words = Vec::<Word>::new();
    let mut boundary = true;
    for (i, part) in pieces.iter().enumerate() {
        if part.trim().is_empty() {
            boundary = true;
            continue;
        }
        let start = times[i] as f64;
        if start >= seconds {
            break;
        }
        if boundary {
            words.push(Word {
                word: String::new(),
                start_time: start,
                end_time: start,
            });
            boundary = false;
        }
        let word = words.last_mut().unwrap();
        word.word.push_str(part);
        word.end_time = times
            .get(i + 1)
            .map(|t| *t as f64)
            .unwrap_or(seconds)
            .min(start + 0.25)
            .min(seconds);
    }
    words
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn groups_indic_marks_and_skips_space_timing() {
        let text = "മല हिंदी தமிழ்";
        let pieces: Vec<_> = text.chars().map(|c| c.to_string()).collect();
        let times: Vec<_> = (0..pieces.len()).map(|i| i as f32 / 10.).collect();
        let words = ctc_words(text, &pieces, &times, 2.);
        assert_eq!(
            words.iter().map(|w| w.word.as_str()).collect::<Vec<_>>(),
            ["മല", "हिंदी", "தமிழ்"]
        );
        assert_eq!(words[1].start_time, times[3] as f64);
    }
}
