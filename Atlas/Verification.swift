enum Destination: Equatable {
    case usb, needsPairing, needsVPN, local
    static func choose(usb: Bool, paired: Bool, vpn: Bool) -> Self {
        if usb { return .usb }
        if !paired { return .needsPairing }
        return vpn ? .local : .needsVPN
    }
}
enum FixVerdict: String {
    case outdated = "No fresh GPS fix"
    case inaccurate = "Insufficient accuracy"
    case mismatch = "Location mismatch"
    case near = "Near target • simulation unconfirmed"
    case verified = "Simulated fix near target"
    static func evaluate(age: Double, accuracy: Double, distance: Double, simulated: Bool?) -> Self {
        guard age >= -1 && age <= 5 else { return .outdated }
        guard accuracy >= 0 && accuracy <= 100 else { return .inaccurate }
        guard distance <= max(20,accuracy) else { return .mismatch }
        return simulated == true ? .verified : .near
    }
}

#if ATLAS_TESTS
@main struct Check {
    static func main() {
        precondition(Destination.choose(usb:false,paired:false,vpn:true) == .needsPairing)
        precondition(Destination.choose(usb:false,paired:false,vpn:false) == .needsPairing)
        precondition(Destination.choose(usb:false,paired:true,vpn:false) == .needsVPN)
        precondition(Destination.choose(usb:false,paired:true,vpn:true) == .local)
        precondition(Destination.choose(usb:true,paired:false,vpn:false) == .usb)
        precondition(FixVerdict.evaluate(age:9,accuracy:1,distance:0,simulated:true) == .outdated)
        precondition(FixVerdict.evaluate(age:1,accuracy:1000,distance:0,simulated:true) == .inaccurate)
        precondition(FixVerdict.evaluate(age:1,accuracy:10,distance:150,simulated:true) == .mismatch)
        precondition(FixVerdict.evaluate(age:1,accuracy:10,distance:1,simulated:nil) == .near)
        precondition(FixVerdict.evaluate(age:1,accuracy:10,distance:1,simulated:false) == .near)
        precondition(FixVerdict.evaluate(age:1,accuracy:10,distance:1,simulated:true) == .verified)
        print("11 session and location checks passed")
    }
}
#endif
