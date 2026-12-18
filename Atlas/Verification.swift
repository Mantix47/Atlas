import Foundation

enum PairImportError: String, LocalizedError {
    case read = "Cannot read the file. Save it in Files under On My iPhone, then select the downloaded copy."
    case size = "File is empty or larger than 1 MB. Select the original pairingFile.plist."
    case format = "Not a readable property list. Select the file itself, not a link or ZIP."
    case missing = "Remote pairing fields missing. Choose the Remote Pairing export, not a Lockdown-only file."
    case invalid = "Invalid remote pairing data. Export a new RPPairing file."
    case save = "Cannot save the pairing. Unlock your phone and check available storage."
    var errorDescription: String? { rawValue }
}

enum PairImport {
    static func normalized(_ data:Data) throws -> Data {
        guard !data.isEmpty, data.count <= 1048576 else { throw PairImportError.size }
        guard let obj = try? PropertyListSerialization.propertyList(from:data,format:nil),
              let dict = obj as? [String:Any] else { throw PairImportError.format }
        guard let pub = dict["public_key"] as? Data, let priv = dict["private_key"] as? Data,
              let id = dict["identifier"] as? String else { throw PairImportError.missing }
        guard pub.count == 32, priv.count == 32, !id.isEmpty else { throw PairImportError.invalid }
        var output: [String:Any] = ["public_key":pub,"private_key":priv,"identifier":id]
        if let irk = dict["alt_irk"] as? Data { output["alt_irk"] = irk }
        return try PropertyListSerialization.data(fromPropertyList:output,format:.xml,options:0)
    }
}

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
        let fake: [String:Any] = ["public_key":Data(repeating:1,count:32),"private_key":Data(repeating:2,count:32),"identifier":"test","HostID":"test","alt_irk":Data(count:16)]
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let input = try! PropertyListSerialization.data(fromPropertyList:fake,format:format,options:0)
            let normalized = try! PairImport.normalized(input)
            let parsed = try! PropertyListSerialization.propertyList(from:normalized,format:nil) as! [String:Any]
            precondition(parsed.count == 4 && parsed["HostID"] == nil && parsed["alt_irk"] != nil)
        }
        let lockdown = try! PropertyListSerialization.data(fromPropertyList:["HostID":"test"],format:.xml,options:0)
        var broken = fake
        broken["private_key"] = Data(count:3)
        let bad = try! PropertyListSerialization.data(fromPropertyList:broken,format:.xml,options:0)
        for (data,reason) in [(Data(),PairImportError.size),(Data(count:1048577),.size),(Data("bad".utf8),.format),(lockdown,.missing),(bad,.invalid)] {
            do { _ = try PairImport.normalized(data); fatalError("accepted invalid data") }
            catch { precondition((error as? PairImportError) == reason) }
        }
        print("7 pairing import checks passed")
        print("11 session and location checks passed")
    }
}
#endif
