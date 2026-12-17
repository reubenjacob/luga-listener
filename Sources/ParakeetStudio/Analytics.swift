import SwiftUI
import Darwin

private struct ProcessSample {
    let time = ProcessInfo.processInfo.systemUptime
    let cpuSeconds: Double?
    let footprint: Double?

    init() {
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            let user = usage.ru_utime, system = usage.ru_stime
            cpuSeconds = Double(user.tv_sec + system.tv_sec) + Double(user.tv_usec + system.tv_usec) / 1_000_000
        } else {
            cpuSeconds = nil
        }

        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        footprint = result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }
}

struct AnalyticsView: View {
    let latency: Latency
    @State private var cpu: Double?
    @State private var memory: Double?

    var body: some View {
        HStack(spacing: 12) {
            metric("Latest word", latency.latest, "Estimated delay from the end of a word to its first live preview.")
            metric("Mean · 20 words", latency.average, "Average delay over up to 20 recent words.")
            metric("Inference", latency.inference, "Time spent on the latest live transcription call.")
            metric("App CPU", cpu, "100% represents one fully occupied CPU core.", "%.1f%%")
            metric("App memory", memory, "Physical memory footprint of Parakeet Studio.", "%.0f MiB")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Color.primary.opacity(0.035))
        .task {
            var previous = ProcessSample()
            memory = previous.footprint
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let next = ProcessSample()
                memory = next.footprint
                if let start = previous.cpuSeconds, let end = next.cpuSeconds, next.time > previous.time {
                    cpu = 100 * (end - start) / (next.time - previous.time)
                } else { cpu = nil }
                previous = next
            }
        }
    }

    private func metric(_ label: String, _ value: Double?, _ hint: String, _ format: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: format ?? "%.0f ms", format == nil ? $0 * 1000 : $0) } ?? "—")
                .font(.headline.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading).help(hint)
    }
}
