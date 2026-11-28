import Foundation
import Testing
@testable import BelugaCore

/// What the client/server conformance pass asked of the app (docs/CONFORMANCE-v3.md on `v3-server`).
@Suite struct ConformanceTests {
    private func json(_ m: ClientMessage) throws -> JSONValue { try JSONValue.parse(m.text) }

    // MARK: Sync: 404 means deleted

    @Test func syncAnswersByStatus() {
        #expect(SyncAnswer(httpStatus: 200) == .body)
        #expect(SyncAnswer(httpStatus: 304) == .notModified)
        // A part the server no longer has is not a failure: the replica lets go of it.
        #expect(SyncAnswer(httpStatus: 404) == .gone)
        #expect(SyncAnswer(httpStatus: 401) == .failed("HTTP 401"))
        #expect(SyncAnswer(httpStatus: 500) == .failed("HTTP 500"))
    }

    // MARK: photo{requestId, error}

    @Test func photoErrorFrameHasNoPicture() throws {
        let frame = try json(.photoError(requestId: "r7", reason: "Học sinh đang tắt camera."))
        #expect(frame == ["t": "photo", "requestId": "r7", "error": "Học sinh đang tắt camera."])
        #expect(frame["jpeg"] == nil && frame["w"] == nil && frame["h"] == nil)
    }

    @Test func aPictureFrameIsUnchanged() throws {
        let frame = try json(.photo(requestId: "r8", jpeg: Data([1, 2, 3]), w: 4, h: 5))
        #expect(frame["t"]?.string == "photo" && frame["requestId"]?.string == "r8")
        #expect(frame["jpeg"]?.string == Data([1, 2, 3]).base64EncodedString())
        #expect(frame["error"] == nil)
    }

    @Test func everyCaptureFailureIsOneShortVietnameseLine() {
        var seen = Set<String>()
        for failure in CaptureFailure.allCases {
            let text = failure.reason
            #expect(!text.isEmpty && text.count <= 90, "\(failure)")
            #expect(!text.contains("\n"), "\(failure)")
            #expect(text.hasSuffix("."), "\(failure)")
            seen.insert(text)
        }
        #expect(seen.count == CaptureFailure.allCases.count)
    }

    // MARK: ingest without folderId

    @Test func ingestTakesItsFoldersIdFromTheParent() throws {
        guard case .folders(let f) = try ServerMessage.decode(#"""
        {"t":"folders","items":[
          {"id":"f1","name":"Toán 9","ingest":{"jobId":"j1","state":"reading","done":3,"total":10}},
          {"id":"f2","name":"Hóa 9","ingest":{"folderId":"f2","jobId":"j2","state":"done","done":4,"total":4}},
          {"id":"f3","name":"Lý 9"}]}
        """#) else { Issue.record("not folders"); return }
        #expect(f[0].ingest?.folderId == "f1" && f[0].ingest?.done == 3)
        #expect(f[1].ingest?.folderId == "f2")
        #expect(f[2].ingest == nil)
        // And it survives the replica's round trip.
        #expect(Folder.from(f[0].json)?.ingest?.folderId == "f1")
    }
}
