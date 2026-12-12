import AppKit
import Carbon

struct Track: Equatable, Sendable {
    let title: String
    let artist: String
    let artworkURL: URL?

    var menuTitle: String { artist.isEmpty ? title : "\(title) — \(artist)" }
}

struct Playback: Equatable, Sendable {
    let track: Track?
    let isPlaying: Bool
    let volume: Int
    let timeline: PlaybackTimeline?
}

struct PlaybackTimeline: Equatable, Sendable {
    let position: TimeInterval
    let duration: TimeInterval
    let sampledAt: TimeInterval

    func elapsed(at uptime: TimeInterval, isPlaying: Bool) -> TimeInterval {
        let advance = isPlaying ? max(0, uptime - sampledAt) : 0
        return min(max(0, position + advance), duration)
    }
}

enum Spotify {
    static let bundleID = "com.spotify.client"
    static let playbackChanged = Notification.Name("com.spotify.client.PlaybackStateChanged")

    enum Command: Sendable {
        case previous, next, setPlaying(Bool), volume(Int), seek(TimeInterval, track: Track)
    }

    enum State: Equatable, Sendable {
        case connecting, closed, denied, unavailable, ready(Playback)
    }

    private static let queue = DispatchQueue(label: "Tunage.Spotify", qos: .utility)

    static func read(after command: Command?, includeTimeline: Bool) async -> State {
        // A PID target cannot reopen Spotify if it quits while a request is pending.
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first?.processIdentifier else { return .closed }

        return await withCheckedContinuation { continuation in
            queue.async {
                let client = Client(pid: pid)
                do {
                    try client.authorize()
                    if let command { try client.perform(command) }
                    continuation.resume(returning: .ready(try client.read(includeTimeline: includeTimeline)))
                } catch let error as NSError {
                    switch error.code {
                    case Int(errAEEventNotPermitted): continuation.resume(returning: .denied)
                    case Int(procNotFound), Int(connectionInvalid): continuation.resume(returning: .closed)
                    default: continuation.resume(returning: .unavailable)
                    }
                }
            }
        }
    }

    // These four-character codes are from Spotify.app's scripting dictionary (sdef).
    // Use Apple events directly so the app does not launch a script interpreter on each refresh.
    private struct Client {
        typealias Descriptor = NSAppleEventDescriptor
        let target: Descriptor

        init(pid: pid_t) {
            target = Descriptor(processIdentifier: pid)
        }

        func authorize() throws {
            // Let macOS wait for the user's decision without the playback event timeout.
            let status = AEDeterminePermissionToAutomateTarget(
                target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), true
            )
            if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }

        func read(includeTimeline: Bool) throws -> Playback {
            let state = try get("pPlS").enumCodeValue
            let volume = Int(try get("pVol").int32Value)
            let track = state == fourCC("kPSS") ? nil : try readTrack()
            let timeline = includeTimeline && track != nil ? try readTimeline() : nil
            return Playback(track: track, isPlaying: state == fourCC("kPSP"), volume: volume, timeline: timeline)
        }

        func perform(_ command: Command) throws {
            switch command {
            case .previous: _ = try send(fourCC("spfy"), fourCC("Prev"))
            case .setPlaying(let playing): _ = try send(fourCC("spfy"), fourCC(playing ? "Play" : "Paus"))
            case .next: _ = try send(fourCC("spfy"), fourCC("Next"))
            case .volume(let value): try set("pVol", to: Descriptor(int32: Int32(value)))
            case .seek(let position, let track):
                guard try readTrack() == track else { return }
                try set("pPos", to: Descriptor(double: position))
            }
        }

        private func readTimeline() throws -> PlaybackTimeline? {
            do {
                // Spotify returns track duration in milliseconds and player position in seconds.
                let duration = Double(try get("pDur", of: property("pTrk")).int32Value) / 1_000
                guard duration > 0 else { return nil }
                let position = try get("pPos").doubleValue
                guard position.isFinite else { return nil }
                return PlaybackTimeline(position: position, duration: duration, sampledAt: ProcessInfo.processInfo.systemUptime)
            } catch let error as NSError where error.code == Int(errAENoSuchObject) {
                return nil
            }
        }

        private func readTrack() throws -> Track? {
            let current = property("pTrk")
            do {
                guard let title = try get("pnam", of: current).stringValue, !title.isEmpty else { return nil }
                let artist = try get("pArt", of: current).stringValue ?? ""
                let artwork = try get("aUrl", of: current).stringValue.flatMap { URL(string: $0) }
                return Track(title: title, artist: artist, artworkURL: artwork?.scheme == "https" ? artwork : nil)
            } catch let error as NSError where error.code == Int(errAENoSuchObject) {
                // Spotify can clear the current track between the state and track requests.
                return nil
            }
        }

        private func get(_ code: StaticString, of container: Descriptor = .null()) throws -> Descriptor {
            try send(AEEventClass(kAECoreSuite), AEEventID(kAEGetData), object: property(code, of: container))
        }

        private func set(_ code: StaticString, to value: Descriptor) throws {
            _ = try send(AEEventClass(kAECoreSuite), AEEventID(kAESetData), object: property(code), value: value)
        }

        private func property(_ code: StaticString, of container: Descriptor = .null()) -> Descriptor {
            let record = Descriptor.record()
            record.setDescriptor(Descriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
            record.setDescriptor(Descriptor(enumCode: DescType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            record.setDescriptor(Descriptor(typeCode: fourCC(code)), forKeyword: AEKeyword(keyAEKeyData))
            record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            return record.coerce(toDescriptorType: DescType(typeObjectSpecifier))!
        }

        private func send(
            _ eventClass: AEEventClass, _ eventID: AEEventID,
            object: Descriptor? = nil, value: Descriptor? = nil
        ) throws -> Descriptor {
            let event = Descriptor(
                eventClass: eventClass, eventID: eventID, targetDescriptor: target,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            if let object { event.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
            if let value { event.setParam(value, forKeyword: AEKeyword(keyAEData)) }
            let reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 3)
            if let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, code != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(code))
            }
            return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) ?? .null()
        }

        private func fourCC(_ code: StaticString) -> OSType {
            code.withUTF8Buffer { $0.reduce(0) { ($0 << 8) | OSType($1) } }
        }
    }
}
