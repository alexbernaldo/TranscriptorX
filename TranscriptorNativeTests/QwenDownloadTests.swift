import CryptoKit
import Network
import XCTest
@testable import TranscriptorNative

/// A server with one file.
private final class FileServer: URLProtocol {
    nonisolated(unsafe) static var file = Data()
    nonisolated(unsafe) static var ranges: [String] = []
    nonisolated(unsafe) static var status = 206

    static func serve(_ data: Data, status: Int = 206) -> URLSessionConfiguration {
        (file, ranges, self.status) = (data, [], status)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FileServer.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range") ?? ""
        Self.ranges.append(range)
        let limits = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let answer = Self.status == 206 ? Self.file[limits[0]...min(limits[1], Self.file.count - 1)] : Self.file
        client?.urlProtocol(self, didLoad: Data(answer))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A real server of this Mac, which closes the first connection after some bytes.
private final class CuttingServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "cutting-server")
    private var asked: [String] = []
    var ranges: [String] { queue.sync { asked } }

    init(_ file: Data, cut: Int) throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { [self] data, _, _, _ in
                let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                let range = lines.first { $0.lowercased().hasPrefix("range: ") }?.dropFirst("range: ".count) ?? ""
                asked.append(String(range))
                let limits = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
                let body = file[limits[0]...limits[1]]
                let head = "HTTP/1.1 206 Partial Content\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                let sent = asked.count == 1 ? body.prefix(cut) : body
                connection.send(content: Data(head.utf8) + sent, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    func start() async throws -> URL {
        listener.start(queue: queue)
        while listener.port == nil || listener.port == 0 { try await Task.sleep(for: .milliseconds(10)) }
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/file"))
    }

    func stop() { listener.cancel() }
}

final class QwenDownloadTests: XCTestCase {
    private var folder: URL!
    private let data = Data((0..<1_000).map { UInt8($0 % 251) })
    private let url = URL(string: "https://example.com/file")!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: A download that is cut

    func testACutDownloadGoesOnWhereItStopped() async throws {
        let file = folder.appendingPathComponent("file")
        // macOS does not give the first bytes of an answer that is cut at once.
        let data = Data((0..<3_000_000).map { UInt8($0 % 251) })
        let server = try CuttingServer(data, cut: 2_000_000)
        defer { server.stop() }
        let url = try await server.start()
        try await ResumableDownload.run(url, range: 100..<2_900_000, to: file) { _ in }
        XCTAssertEqual(try Data(contentsOf: file), data[100..<2_900_000])
        XCTAssertEqual(server.ranges.count, 2)
        XCTAssertEqual(server.ranges.first, "bytes=100-2899999")
        XCTAssertNotEqual(server.ranges.last, server.ranges.first, "what had arrived is not asked for again")
    }

    func testTheNextTimeItDoesNotBeginAgain() async throws {
        let file = folder.appendingPathComponent("file")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data[0..<600].write(to: file)
        let configuration = FileServer.serve(data)
        try await ResumableDownload.run(url, range: 0..<1_000, to: file, configuration: configuration) { _ in }
        XCTAssertEqual(try Data(contentsOf: file), data)
        try await ResumableDownload.run(url, range: 0..<1_000, to: file, configuration: configuration) { _ in }
        XCTAssertEqual(FileServer.ranges, ["bytes=600-999"], "a complete one asks for nothing")
    }

    func testAServerWithoutRangesOnlyWorksFromTheStart() async throws {
        let file = folder.appendingPathComponent("file")
        try await ResumableDownload.run(url, range: 0..<1_000, to: file, configuration: FileServer.serve(data, status: 200)) { _ in }
        XCTAssertEqual(try Data(contentsOf: file), data)
        try data[0..<10].write(to: file)
        do {
            try await ResumableDownload.run(url, range: 0..<1_000, to: file, configuration: FileServer.serve(data, status: 200)) { _ in }
            XCTFail("the file would be mixed")
        } catch { XCTAssertTrue(error is RemoteModel.DownloadError) }
        XCTAssertEqual(try Data(contentsOf: file), data[0..<10])
    }

    func testADamagedFileIsRemovedAndNeverUsed() async throws {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let model = RemoteModel(repository: "a/b", revision: "c", files: [.init(path: "x/model", bytes: 1_000, sha256: hash)])
        do {
            try await model.fetch(to: folder, configuration: FileServer.serve(Data(repeating: 1, count: 1_000))) { _ in }
            XCTFail("it is another file")
        } catch { XCTAssertTrue(error is RemoteModel.DownloadError) }
        XCTAssertFalse(model.isComplete(in: folder))
        XCTAssertEqual(model.received(in: folder), 0)
        try await model.fetch(to: folder, configuration: FileServer.serve(data)) { _ in }
        XCTAssertTrue(model.isComplete(in: folder))
    }

    // MARK: The part that guesses

    func testItsPiecesMakeAFileOfTheExpectedSize() {
        XCTAssertEqual(Int64(QwenHead.header().count + QwenHead.tensors.map(\.bytes).reduce(0, +)), QwenModel.head.bytes)
        XCTAssertEqual(Set(QwenHead.pieces.flatMap(\.tensors)), Set(QwenHead.tensors.map(\.name)))
        XCTAssertEqual(QwenHead.pieces.map { QwenHead.range(of: $0).upperBound }, [5_335_161_512, 5_368_717_440, 3_325_995_712])
    }

    func testAddsOneToNumbersOf16Bits() {
        // 0, 1, -1 and 0.5
        let values: [UInt16] = [0x0000, 0x3F80, 0xBF80, 0x3F00]
        let result = QwenHead.addingOne(values.withUnsafeBytes { Data($0) }).withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        XCTAssertEqual(result, [0x3F80, 0x4000, 0x0000, 0x3FC0])
    }

    // MARK: The whole

    @MainActor
    func testWithoutSpaceItDoesNotBegin() async throws {
        let download = QwenDownload(folder: folder, freeSpace: { _ in 3_000_000_000 })
        XCTAssertEqual(download.state, .none)
        download.start()
        while download.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        guard case .failed(let message) = download.state else { return XCTFail("there is no space") }
        XCTAssertTrue(message.contains(TXFormat.bytes(3_000_000_000)), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// The real one, 6.5 GB, paused once: `TEST_RUNNER_TX_QWEN_DOWNLOAD=/an/empty/folder`.
    @MainActor
    func testDownloadsTheRealModel() async throws {
        guard let path = ProcessInfo.processInfo.environment["TX_QWEN_DOWNLOAD"] else { throw XCTSkip("needs TX_QWEN_DOWNLOAD") }
        let place = URL(fileURLWithPath: path)
        let download = QwenDownload(folder: place)
        download.start()
        try await Task.sleep(for: .seconds(8))
        download.pause()
        while download.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        guard case .paused(let received) = download.state else { return XCTFail("\(download.state)") }
        XCTAssertGreaterThan(received, 0)
        // Another app that opens finds it as it was.
        let next = QwenDownload(folder: place)
        XCTAssertEqual(next.state, .paused(received))
        var isReady = false
        next.start { isReady = true }
        while next.isRunning { try await Task.sleep(for: .milliseconds(200)) }
        XCTAssertEqual(next.state, .ready)
        XCTAssertTrue(isReady)
        XCTAssertTrue(QwenModel.isComplete(in: place))
    }
}
