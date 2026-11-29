@testable import PulseCore

/// 测试里给项目产物匹配器注入的「盘上什么都没有」:不在任何仓库里,产物目录是空的。
/// 匹配器的默认探测是「一律读不了」(漏传 = 全部落先检查),所以要安全档的用例得显式传这个。
extension ArtifactContentProbes {
    static let nothingOnDisk = ArtifactContentProbes(
        enclosingRepository: { _ in .none },
        filePrefix: { _, _ in nil },
        childNames: { _ in [] }
    )
}
