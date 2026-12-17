use cpal::{
    traits::{DeviceTrait, HostTrait, StreamTrait},
    FromSample, Sample, SampleFormat, SizedSample,
};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc::{sync_channel, RecvTimeoutError, SyncSender},
    Arc,
};
use studio_engine::*;

fn ranked() -> Result<Vec<(cpal::Device, String, u32, u16)>> {
    let mut all = vec![];
    for device in cpal::default_host().input_devices()? {
        if let (Ok(name), Ok(config)) = (device.name(), device.default_input_config()) {
            all.push((device, name, config.sample_rate().0, config.channels()));
        }
    }
    all.sort_by_key(|(_, _, rate, ch)| std::cmp::Reverse((*rate, (*ch).min(2))));
    Ok(all)
}

pub fn devices() -> Result<Vec<String>> {
    Ok(ranked()?
        .into_iter()
        .map(|(_, name, rate, ch)| format!("{name} · {} kHz · {ch} ch", rate as f64 / 1000.))
        .collect())
}

// Box-filter downmix. Keep fractional frame weights across callbacks.
fn build<T: SizedSample>(
    device: &cpal::Device,
    cfg: &cpal::StreamConfig,
    tx: SyncSender<[f32; 320]>,
    failed: Arc<AtomicBool>,
) -> Result<cpal::Stream>
where
    f32: FromSample<T>,
{
    let channels = cfg.channels as usize;
    let mut converter = audio::MonoConverter::new(cfg.sample_rate.0 as usize);
    let mut block = [0f32; 320];
    let mut filled = 0;
    let error = failed.clone();
    Ok(device.build_input_stream(
        cfg,
        move |data: &[T], _| {
            for frame in data.chunks_exact(channels) {
                let value =
                    frame.iter().map(|&v| f32::from_sample(v)).sum::<f32>() / channels as f32;
                converter.frame(value, |sample| {
                    block[filled] = sample;
                    filled += 1;
                    if filled == block.len() {
                        filled = 0;
                        if tx.try_send(block).is_err() {
                            failed.store(true, Ordering::Release);
                        }
                    }
                });
                if failed.load(Ordering::Acquire) {
                    return;
                }
            }
        },
        move |_| error.store(true, Ordering::Release),
        None,
    )?)
}
pub fn microphone(
    name: &str,
    stop: &AtomicBool,
    mut consume: impl FnMut(&[f32]) -> Result<()>,
) -> Result<()> {
    let device = ranked()?
        .into_iter()
        .find(|(_, n, rate, ch)| {
            name.is_empty()
                || name == n
                || name == format!("{n} · {} kHz · {ch} ch", *rate as f64 / 1000.)
        })
        .map(|v| v.0)
        .ok_or("Input device unavailable")?;
    let config = device.default_input_config()?;
    let (tx, rx) = sync_channel(400);
    let failed = Arc::new(AtomicBool::new(false));
    let cfg = config.config();
    let stream = match config.sample_format() {
        SampleFormat::F32 => build::<f32>(&device, &cfg, tx, failed.clone())?,
        SampleFormat::I16 => build::<i16>(&device, &cfg, tx, failed.clone())?,
        SampleFormat::U16 => build::<u16>(&device, &cfg, tx, failed.clone())?,
        SampleFormat::I32 => build::<i32>(&device, &cfg, tx, failed.clone())?,
        _ => return Err("Unsupported input format".into()),
    };
    stream.play()?;
    while !stop.load(Ordering::Acquire) && !failed.load(Ordering::Acquire) {
        match rx.recv_timeout(std::time::Duration::from_millis(100)) {
            Ok(b) => consume(&b)?,
            Err(RecvTimeoutError::Timeout) => continue,
            Err(_) => return Err("Microphone disconnected".into()),
        }
    }
    drop(stream);
    for b in rx.try_iter() {
        consume(&b)?
    }
    if failed.load(Ordering::Acquire) {
        return Err("Device error or eight-second audio queue overrun".into());
    }
    Ok(())
}
