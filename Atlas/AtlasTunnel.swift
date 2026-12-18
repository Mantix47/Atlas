import Foundation

enum LocalRoute {
    static let host = "10.7.1.1"
    static let peer = "10.7.0.1"
    // Only reflect the device's own IPv4 packets for the configured peer.
    // Swapping endpoints preserves the IPv4 and transport checksum sums.
    static func reflect(_ input: Data) -> Data? {
        guard input.count >= 20 else { return nil }
        var packet = [UInt8](input)
        let header = Int(packet[0] & 15) * 4
        guard packet[0] >> 4 == 4, header >= 20, header <= packet.count,
              Int(packet[2])*256 + Int(packet[3]) == packet.count,
              packet[12...15].elementsEqual([10,7,1,1]),
              packet[16...19].elementsEqual([10,7,0,1]) else { return nil }
        for i in 12...15 { packet.swapAt(i,i+4) }
        return Data(packet)
    }
}

#if TUNNEL_TEST
@main enum TestLocalRoute {
    static func main() {
        let bytes: [UInt8] = [69,0,0,24,0,0,0,0,64,17,0,0,10,7,1,1,10,7,0,1,5,6,7,8]
        let output = LocalRoute.reflect(Data(bytes))!
        precondition(output[12...19].elementsEqual([10,7,0,1,10,7,1,1]))
        precondition(output.suffix(4).elementsEqual([5,6,7,8]))
        precondition(LocalRoute.reflect(output) == nil)
        precondition(LocalRoute.reflect(Data()) == nil)
        for (i,value) in [(0,0x65),(0,0x41),(0,0x4f),(3,27),(12,1),(16,8)] {
            var bad = bytes
            bad[i] = UInt8(value)
            precondition(LocalRoute.reflect(Data(bad)) == nil)
        }
        print("10 local route checks passed")
    }
}
#else
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let io = DispatchQueue(label:"AtlasTunnel.local")
    private var running = false
    override func startTunnel(options: [String:NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let config = NEPacketTunnelNetworkSettings(tunnelRemoteAddress:LocalRoute.peer)
        let mask = "255.255.255.255"
        let ipv4 = NEIPv4Settings(addresses:[LocalRoute.host],subnetMasks:[mask])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress:LocalRoute.peer,subnetMask:mask)]
        ipv4.excludedRoutes = [NEIPv4Route.default()]
        config.ipv4Settings = ipv4
        setTunnelNetworkSettings(config) { error in
            if let error { completionHandler(error); return }
            self.io.async {
                self.running = true
                self.receive()
                completionHandler(nil)
            }
        }
    }
    private func receive() {
        guard running else { return }
        packetFlow.readPackets { packets,families in
            self.io.async {
                guard self.running else { return }
                var output = [Data]()
                for (data,family) in zip(packets,families) where family.int32Value == AF_INET {
                    if let response = LocalRoute.reflect(data) { output.append(response) }
                }
                if !output.isEmpty {
                    _ = self.packetFlow.writePackets(output,withProtocols:Array(repeating:NSNumber(value:AF_INET),count:output.count))
                }
                self.receive()
            }
        }
    }
    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        io.async { self.running = false; completionHandler() }
    }
}
#endif
