import PulseCore

/// 测试里给项目产物匹配器注入的「盘上什么都没有」(p7-cleaner/11):不在任何仓库里,产物目录是空的。
/// 清理模型的默认探测是真实读盘(`.live`;匹配器的默认值更严,是一律读不了),而测试用的是假路径——
/// 真盘上读不到就会被当成「没查完」,产物全落「先检查」。要测内容检查本身的用例自己注入别的探测。
public extension ArtifactContentProbes {
    static let nothingOnDisk = ArtifactContentProbes(
        enclosingRepository: { _ in .none },
        filePrefix: { _, _ in nil },
        childNames: { _ in [] }
    )
}
