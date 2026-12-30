import Darwin
import Foundation

enum SystemClock {
    static let bootID: String = {
        var count: Int = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &count, nil, 0) == 0, count > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: count)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &count, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }()
    private static let secondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()
    static var continuous: TimeInterval { Double(mach_continuous_time()) * secondsPerTick }
}
