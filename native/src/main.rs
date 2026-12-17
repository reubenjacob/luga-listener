use parakeet_native::api;
fn main() -> Result<(), String> {
    let args: Vec<_> = std::env::args().skip(1).collect();
    if args.first().is_some_and(|s| s == "mic") {
        std::thread::spawn(|| {
            let _ = std::io::stdin().read_line(&mut String::new());
            api::stop()
        });
    }
    api::command(args)
}
