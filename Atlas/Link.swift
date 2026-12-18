import Foundation
import Network
import ActivityKit
import Combine

final class AtlasLink: ObservableObject {
    @Published var status = "Off"
    @Published var code = ""
    private var listener: NWListener?
    private var peer: NWConnection?
    private var timer: Timer?
    private var sample = "idle\n"
    private var writing = false
    private var activity: Activity<JourneyStatus>?
    func update(_ point: Spot?) {
        sample = point.map { "\($0.latitude) \($0.longitude)\n" } ?? "idle\n"
    }
    func live(_ mode:String?, _ count:Int) {
        let old = activity
        guard let mode else {
            activity = nil
            Task { await old?.end(nil,dismissalPolicy:.immediate) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent<JourneyStatus.ContentState>(state:.init(mode:mode,points:count), staleDate:Date().addingTimeInterval(300))
        if let old { Task { await old.update(content) } }
        else { activity = try? Activity.request(attributes:JourneyStatus(started:Date()),content:content,pushType:nil) }
    }
    func close(_ reason:String = "Off") {
        timer?.invalidate(); timer = nil
        peer?.cancel(); peer = nil; listener?.cancel(); listener = nil
        code = ""; status = reason; writing = false
    }
    func open() {
        close()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:49172)
        do {
            let server = try NWListener(using:params)
            listener = server
            code = String(Int.random(in:10000000...99999999))
            status = "Waiting for USB"
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server, self.listener === server else { return }
                if case .failed = state { self.close("USB unavailable") }
            }
            server.newConnectionHandler = { [weak self] connection in
                guard let self, self.peer == nil else { connection.cancel(); return }
                self.peer = connection
                connection.start(queue:.main)
                connection.receive(minimumIncompleteLength:9,maximumLength:9) { [weak self] data,_,_,_ in
                    guard let self, self.peer === connection else { return }
                    guard data == Data((self.code+"\n").utf8) else { self.close("Code rejected"); return }
                    self.status = "USB connected"
                    self.code = ""
                    self.timer = Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) { [weak self] _ in
                        guard let self, !self.writing else { return }
                        self.writing = true
                        connection.send(content:Data(self.sample.utf8),completion:.contentProcessed { [weak self] error in
                            guard let self, self.peer === connection else { return }
                            self.writing = false
                            if error != nil { self.close("Disconnected") }
                        })
                    }
                }
            }
            server.start(queue:.main)
        } catch { close("USB unavailable") }
    }
}
