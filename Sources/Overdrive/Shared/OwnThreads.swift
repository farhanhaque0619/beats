import Darwin
import Foundation

/// Overdrive's own threads, to tell the equalizer's work apart from everything else.
///
/// Core Audio runs the equalizer on a real-time thread it names "com.apple.audio.…", so the
/// processor time of those threads is what the equalizer costs. Reading it is a handful of
/// system calls, done only when a reading is taken anyway.
enum OwnThreads {
    /// Processor seconds each audio thread has used so far, by thread ID.
    static func audioThreadSeconds() -> [UInt64: Double] {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [:] }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: list)),
                vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)
            )
        }

        var result: [UInt64: Double] = [:]
        for index in 0..<Int(count) {
            let thread = list[index]
            var info = thread_extended_info_data_t()
            var infoCount = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<natural_t>.size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &infoCount)
                }
            }
            guard status == KERN_SUCCESS else { continue }
            let name = withUnsafeBytes(of: info.pth_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard name.hasPrefix("com.apple.audio") else { continue }

            var identifier = thread_identifier_info_data_t()
            var identifierCount = mach_msg_type_number_t(MemoryLayout<thread_identifier_info_data_t>.size / MemoryLayout<natural_t>.size)
            let found = withUnsafeMutablePointer(to: &identifier) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(identifierCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &identifierCount)
                }
            }
            let id = found == KERN_SUCCESS ? identifier.thread_id : UInt64(thread)
            // Both times are in nanoseconds.
            result[id] = Double(info.pth_user_time &+ info.pth_system_time) / 1_000_000_000
        }
        return result
    }

    /// Seconds of audio-thread work between two readings. Threads that ended in between
    /// are left out; threads that started count from zero.
    static func seconds(from before: [UInt64: Double], to after: [UInt64: Double]) -> Double {
        after.reduce(0) { total, entry in
            total + max(entry.value - (before[entry.key] ?? 0), 0)
        }
    }
}
