import Foundation
import Network
import os
import PulseCore
import RemoteLinkCore
import RemoteLinkHost

// 副屏的监听适配器(phone-view/01,ADR-0014):只在给定地址上听,每个请求过 remote-link 的
// Gate,只读。解析与路由在 PulseCore 的 PhoneViewHTTP。

struct PhoneViewListenerFactory: ListenerFactory {
    let snapshot: PhoneViewSnapshotBox

    func listen(on address: NetAddress, port: Int, gate: Gate) async throws -> any LinkListener {
        try await PhoneViewListener.start(address: address, port: port, gate: gate, snapshot: snapshot)
    }
}

/// `@unchecked Sendable` 前提:可变状态 `connections` 只在串行队列 `queue` 上读写。
final class PhoneViewListener: LinkListener, @unchecked Sendable {
    enum ListenError: Error {
        case unavailable(String)
    }

    /// 同时连接上限与单连接总时限:副屏一次只有一个请求,超出的是异常来源。
    private static let maxConnections = 8
    private static let connectionTimeout: TimeInterval = 10
    private static let startStopTimeout: TimeInterval = 5

    let port: Int
    private let listener: NWListener
    private let queue: DispatchQueue
    private let closed: AsyncStream<Void>
    private let gate: Gate
    private let snapshot: PhoneViewSnapshotBox
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    private init(
        listener: NWListener,
        port: Int,
        queue: DispatchQueue,
        closed: AsyncStream<Void>,
        gate: Gate,
        snapshot: PhoneViewSnapshotBox
    ) {
        self.listener = listener
        self.port = port
        self.queue = queue
        self.closed = closed
        self.gate = gate
        self.snapshot = snapshot
    }

    static func start(
        address: NetAddress,
        port: Int,
        gate: Gate,
        snapshot: PhoneViewSnapshotBox
    ) async throws -> PhoneViewListener {
        guard let requested = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            throw ListenError.unavailable("端口无效:\(port)")
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address.description), port: requested)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "pulse.phone-view")
        let (ready, readyInput) = AsyncStream.makeStream(of: Bool.self)
        let (closed, closedInput) = AsyncStream.makeStream(of: Void.self)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                readyInput.yield(true)
                readyInput.finish()
            case let .failed(error):
                LogService.error("副屏监听失败:\(error)", category: "PhoneView")
                listener.cancel()
            case .cancelled:
                readyInput.finish()
                closedInput.finish()
            default:
                break
            }
        }
        // 监听器要先有 handler 才能启动;拿到实例后再换成真正的处理。
        let holder = OSAllocatedUnfairLock<PhoneViewListener?>(initialState: nil)
        listener.newConnectionHandler = { connection in
            guard let server = holder.withLock({ $0 }) else {
                connection.cancel()
                return
            }
            server.accept(connection)
        }
        listener.start(queue: queue)
        // 到点还没就绪(地址刚消失等)就取消,下面的流随之结束。
        let deadline = DispatchWorkItem { listener.cancel() }
        queue.asyncAfter(deadline: .now() + startStopTimeout, execute: deadline)
        var isReady = false
        for await value in ready {
            isReady = value
        }
        deadline.cancel()
        guard isReady, let bound = listener.port else {
            listener.cancel()
            throw ListenError.unavailable("\(address):\(port) 听不了")
        }
        let server = PhoneViewListener(
            listener: listener,
            port: Int(bound.rawValue),
            queue: queue,
            closed: closed,
            gate: gate,
            snapshot: snapshot
        )
        holder.withLock { $0 = server }
        return server
    }

    func stop() async {
        queue.async { [self] in
            connections.values.forEach { $0.cancel() }
            connections = [:]
            listener.cancel()
        }
        // HostLink 停机时本任务已被取消,直接读流会立刻返回、端口还没放出来。
        let closed = closed
        let queue = queue
        await Task.detached {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumed = OSAllocatedUnfairLock(initialState: false)
                let resume: @Sendable () -> Void = {
                    let first = resumed.withLock { done in
                        defer { done = true }
                        return !done
                    }
                    if first {
                        continuation.resume()
                    }
                }
                queue.asyncAfter(deadline: .now() + Self.startStopTimeout, execute: resume)
                Task {
                    for await _ in closed {}
                    resume()
                }
            }
        }.value
    }

    // MARK: 连接处理(全在 queue 上)

    private func accept(_ connection: NWConnection) {
        guard connections.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed:
                connection.cancel()
            case .cancelled:
                self?.connections[id] = nil
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectionTimeout) { connection.cancel() }
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let buffer = buffer + (data ?? Data())
            switch PhoneViewHTTP.parse(buffer) {
            case let .request(request):
                send(response(to: request, from: connection.endpoint), on: connection)
            case .incomplete where !isComplete && error == nil:
                receive(on: connection, buffer: buffer)
            case .incomplete, .invalid:
                connection.cancel()
            }
        }
    }

    private func response(to request: PhoneViewHTTP.Request, from endpoint: NWEndpoint) -> PhoneViewHTTP.Response {
        guard case let .hostPort(host, _) = endpoint else { return .error(403, "forbidden_network") }
        return switch gate.rejection(source: "\(host)", token: request.token) {
        case .unauthorized: .error(401, "unauthorized")
        case .forbiddenSource: .error(403, "forbidden_network")
        case nil: serve(request)
        }
    }

    private func serve(_ request: PhoneViewHTTP.Request) -> PhoneViewHTTP.Response {
        let response = PhoneViewHTTP.respond(
            to: request,
            snapshot: snapshot.withLock { $0.snapshot },
            icons: snapshot.withLock { $0.icons },
            details: snapshot.withLock { $0.details }
        )
        if response.status == 200 {
            snapshot.withLock { $0.servedAt = .now }
        }
        return response
    }

    private func send(_ response: PhoneViewHTTP.Response, on connection: NWConnection) {
        connection.send(content: response.serialized, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
