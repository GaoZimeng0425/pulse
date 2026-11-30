import CryptoKit
import Foundation
@testable import PulseCore

/// 测试里手写 git 索引字节的小工具(按 git 索引格式的公开说明;形状对着真 git 写出的文件核过)。
/// 与 `GitIndexFile` 的读法不同源:读与写同错时,还有 `GitIndexFileTests` 里拿真 git 生成的索引兜底。
enum GitIndexFixture {
    static func be32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    static func be16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    /// git 的「偏移编码」变长整数:末字节放最低 7 位,往高每多一组就减一、并置高位表示后面还有。
    static func varint(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(value & 0x7F)]
        var higher = value >> 7
        while higher > 0 {
            higher -= 1
            bytes.insert(UInt8(0x80 | (higher & 0x7F)), at: 0)
            higher >>= 7
        }
        return bytes
    }

    static func entry(
        _ path: String,
        version: UInt32,
        extendedFlags: UInt16? = nil,
        previousPath: String = ""
    ) -> [UInt8] {
        var bytes: [UInt8] = []
        // ctime / mtime / dev / ino / mode / uid / gid / size:数值与本题无关,随手给。
        bytes += be32(1_700_000_000) + be32(0) + be32(1_700_000_000) + be32(0)
        bytes += be32(7) + be32(8) + be32(0o100644) + be32(501) + be32(20) + be32(1234)
        bytes += [UInt8](repeating: 0xAB, count: 20)
        let name = Array(path.utf8)
        let flags = UInt16(extendedFlags == nil ? 0 : 0x4000) | UInt16(min(name.count, 0xFFF))
        bytes += be16(flags)
        if let extendedFlags {
            bytes += be16(extendedFlags)
        }
        if version == 4 {
            let previous = Array(previousPath.utf8)
            let shared = zip(previous, name).prefix(while: { $0 == $1 }).count
            // 一个变长整数:上一条末尾去掉几个字节得到公共前缀;flags 里记的是全名长度,
            // 写下的只有公共前缀之后的那一节;最后一个 NUL,不补齐。
            bytes += varint(UInt64(previous.count - shared)) + name[shared...] + [0]
        } else {
            bytes += name
            // 至少一个 NUL 结尾,并把整条补齐到 8 字节的整数倍。
            repeat {
                bytes.append(0)
            } while bytes.count % 8 != 0
        }
        return bytes
    }

    static func index(
        version: UInt32,
        entries: [[UInt8]],
        extensions: [(signature: String, body: [UInt8])] = []
    ) -> Data {
        var bytes: [UInt8] = Array("DIRC".utf8) + be32(version) + be32(UInt32(entries.count))
        for e in entries {
            bytes += e
        }
        for ext in extensions {
            bytes += Array(ext.signature.utf8) + be32(UInt32(ext.body.count)) + ext.body
        }
        // 尾部校验和 = 前面全部字节的 SHA-1(与真 git 一致;「哪些字节参与计算」由拿真 git
        // 生成的索引那条对照另行验证)。
        bytes += Array(Insecure.SHA1.hash(data: Data(bytes)))
        return Data(bytes)
    }

    /// 一份跟踪着这些路径的版本 2 索引。
    static func tracking(_ paths: [String]) -> Data {
        index(version: 2, entries: paths.map { entry($0, version: 2) })
    }
}
