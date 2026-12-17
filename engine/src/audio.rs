use crate::RATE;

/// Fractional box filter. Each input frame spans RATE ticks, each output
/// sample spans input_rate ticks, including across callback boundaries.
pub struct MonoConverter {
    input_rate: usize,
    remaining: usize,
    sum: f32,
}

impl MonoConverter {
    pub fn new(input_rate: usize) -> Self {
        assert_ne!(input_rate, 0);
        Self {
            input_rate,
            remaining: input_rate,
            sum: 0.0,
        }
    }

    pub fn frame(&mut self, mono: f32, mut emit: impl FnMut(f32)) {
        let mut weight = RATE;
        while weight > 0 {
            let used = weight.min(self.remaining);
            self.sum += mono * used as f32;
            self.remaining -= used;
            weight -= used;
            if self.remaining == 0 {
                emit(self.sum / self.input_rate as f32);
                self.remaining = self.input_rate;
                self.sum = 0.0;
            }
        }
    }
}

#[test]
fn maintains_sample_clock() {
    for hz in [8000, 16000, 44100, 48000, 96000] {
        let mut converter = MonoConverter::new(hz);
        let mut count = 0;
        for _ in 0..hz {
            converter.frame(0.25, |sample| {
                assert_eq!(sample, 0.25);
                count += 1;
            });
        }
        assert_eq!(count, RATE);
    }
}
