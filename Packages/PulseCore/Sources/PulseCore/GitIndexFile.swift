import CryptoKit
import Foundation

// MARK: - git 索引文件(p7-cleaner/11):仓库跟踪着哪些路径

//
// 项目产物里有没有被 git 跟踪的文件,答案在仓库元数据目录下的 `index` 文件里。这里自己读它,
// 不起 git 子进程:对齐对象与上游都是起 git,并各自为「仓库自己的配置可能借机执行程序」
// 「Apple 的 git 垫片在没装命令行工具时会弹安装框」打补丁;只读文件没有这些面。代价是正确性
// 要自己担保——格式按 git 索引格式的公开说明写,另拿真 git 生成的索引对照(`GitIndexFileTests`);
// 读不懂一律报读不了,调用方落「先检查」,不猜。
//   · 条目版本 2 / 3:62 字节定长头(v3 且带扩展标志时再多 2 字节)+ 路径 + NUL,整条补齐到
//     8 字节的整数倍。路径名长度在 flags 里只有 12 位,超过 4095 字节的只能靠 NUL 找结尾,
//     所以一律靠 NUL。
//   · 条目版本 4:路径相对上一条压缩——先一个变长整数(上一条末尾去掉几个字节得到公共前缀),
//     再是公共前缀之后的那一节(全名长度记在 flags 里;长度位到顶 0xFFF 的不认识),最后一个 NUL,
//     不补齐。这个形状是对着真 git 写出的字节核过的,别凭印象改。
//   · 条目后面的扩展块按登记的大小跳过;「link」= 拆分索引,条目分散在别的文件里,不读。
//   · 尾部的校验和(前文全部字节的 SHA-1)要验:坏掉的索引(写到一半、盘出错)照样可能解析得通,
//     只是少了一条被跟踪的路径——读出来就成了「没被跟踪」。校验不过整份报读不了。

/// git 索引文件(`.git/index`)的读法。
enum GitIndexFile {
    enum ReadResult: Sendable, Equatable {
        /// 全部条目的路径,相对仓库根,按文件里的顺序。稀疏索引的目录条目带尾斜杠,原样给出。
        case tracked([String])
        /// 读不了:`reason` 是给人看的一句话。
        case unreadable(reason: String)
    }

    static func trackedPaths(in data: Data) -> ReadResult {
        do {
            return try .tracked(parse([UInt8](data)))
        } catch let failure as IndexError {
            return .unreadable(reason: failure.message)
        } catch {
            return .unreadable(reason: "索引文件读不了")
        }
    }

    private struct IndexError: Error {
        let message: String
    }

    private static func parse(_ bytes: [UInt8]) throws -> [String] {
        // 先验校验和(前文全部字节的 SHA-1):12 字节的头 + 至少 20 字节的尾部。
        guard bytes.count >= 32 else { throw IndexError(message: "索引文件不完整") }
        let checksum: [UInt8] = Array(bytes[(bytes.count - 20)...])
        let computed = Insecure.SHA1.hash(data: Data(bytes[..<(bytes.count - 20)]))
        guard computed.withUnsafeBytes({ Array($0) }) == checksum else {
            throw IndexError(message: "校验和对不上,索引文件坏了")
        }
        var reader = ByteReader(bytes)
        let signature = try reader.take(4)
        guard signature == Array("DIRC".utf8) else { throw IndexError(message: "不是 git 索引文件") }
        let version = try reader.u32()
        let entryCount = try Int(reader.u32())
        guard (2 ... 4).contains(version) else { throw IndexError(message: "不认识的索引版本 \(version)") }
        // 一条至少 62 字节:头上的条目数超出文件长度的,不给它分配内存。
        guard entryCount <= (reader.remaining - 20) / 62 else {
            throw IndexError(message: "条目数与文件长度对不上")
        }

        var paths: [String] = []
        paths.reserveCapacity(entryCount)
        // v4 的路径相对上一条压缩:上一条按字节留着。
        var previous: [UInt8] = []
        for _ in 0 ..< entryCount {
            guard reader.remaining >= 62 else { throw IndexError(message: "条目没写完") }
            // 前 60 字节是文件状态与对象编号,与「跟踪着哪些路径」无关。
            try reader.skip(60)
            let flags = try reader.u16()
            let hasExtendedFlags = version >= 3 && flags & 0x4000 != 0
            let nameLength = Int(flags & 0x0FFF)
            if hasExtendedFlags {
                try reader.skip(2)
            }
            let name: [UInt8]
            if version == 4 {
                guard nameLength < 0x0FFF else { throw IndexError(message: "路径名超过 4095 字节的条目不认识") }
                let stripped = try reader.varint()
                guard stripped <= previous.count else { throw IndexError(message: "条目的路径与上一条对不上") }
                let shared = Array(previous.dropLast(stripped))
                // flags 里记的是全名长度:实际写下的只有公共前缀之后的那一节。
                guard nameLength >= shared.count else { throw IndexError(message: "条目的路径与上一条对不上") }
                name = try shared + (reader.take(nameLength - shared.count))
                guard try reader.take(1) == [0] else { throw IndexError(message: "条目的路径没有结尾") }
            } else {
                guard let end = reader.index(of: 0) else { throw IndexError(message: "条目的路径没有结尾") }
                name = try reader.take(end - reader.position)
                try reader.skip(1)
                // 条目定长部分 + 路径 + 结尾 NUL 之后,再补 NUL 到 8 字节的整数倍。
                let fixed = hasExtendedFlags ? 64 : 62
                try reader.skip((8 - (fixed + name.count + 1) % 8) % 8)
            }
            previous = name
            // 路径按 UTF-8 读;读不出(不是合法 UTF-8 的路径名)就整份报读不了,不拿替换字符去比——
            // 那会把「被跟踪」比成「没跟踪」。
            guard let path = String(bytes: name, encoding: .utf8) else {
                throw IndexError(message: "条目的路径不是合法的 UTF-8")
            }
            paths.append(path)
        }

        // 扩展块:4 字节签名 + 4 字节长度(不含这 8 字节)+ 内容。
        while reader.remaining > 20 {
            let signature = try reader.take(4)
            let size = try Int(reader.u32())
            if signature == Array("link".utf8) {
                throw IndexError(message: "拆分索引:条目分散在别的文件里")
            }
            try reader.skip(size)
        }
        guard reader.remaining == 20 else { throw IndexError(message: "尾部校验和没写完") }
        return paths
    }

    /// 顺序读字节的游标。取不够就抛,不崩——索引是外部文件,按不可信输入对待。
    private struct ByteReader {
        private let bytes: [UInt8]
        private(set) var position = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var remaining: Int {
            bytes.count - position
        }

        /// 接下来 count 个字节;不够就抛。
        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= remaining else { throw IndexError(message: "索引文件不完整") }
            defer { position += count }
            return Array(bytes[position ..< position + count])
        }

        mutating func skip(_ count: Int) throws {
            _ = try take(count)
        }

        mutating func u32() throws -> UInt32 {
            let b = try take(4)
            return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
        }

        mutating func u16() throws -> UInt16 {
            let b = try take(2)
            return UInt16(b[0]) << 8 | UInt16(b[1])
        }

        /// 从游标起到文件结尾,第一个 0 的下标;没有 = nil。
        func index(of value: UInt8) -> Int? {
            bytes[position...].firstIndex(of: value)
        }

        /// git 的「偏移编码」变长整数:每字节 7 位,高位表示后面还有;续接的每一组比实际值小一。
        mutating func varint() throws -> Int {
            var byte = try take(1)[0]
            var value = Int(byte & 0x7F)
            while byte & 0x80 != 0 {
                guard value <= Int.max / 128 - 1 else { throw IndexError(message: "变长整数溢出") }
                value += 1
                byte = try take(1)[0]
                value = value << 7 + Int(byte & 0x7F)
            }
            return value
        }
    }
}
