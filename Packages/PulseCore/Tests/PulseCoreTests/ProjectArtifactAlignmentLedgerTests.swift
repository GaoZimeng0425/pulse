@testable import PulseCore
import XCTest

/// 对齐对象的产物清单账本(p7-cleaner/11):它的 purge 认哪些目录,我们这边每一种都要有同名规则。
/// 它的许可是 GPL——这里只取「它认哪些目录名」这一项事实,规则是 Pulse 自己写的,零搬码。
/// 与上游 purge-app 的搬运账本(`ProjectArtifactPortLedgerTests`)分开:那边的行可以往严里落、
/// 可以不搬并记档;这边是「认得一样多」,没有不搬的余地。
final class ProjectArtifactAlignmentLedgerTests: XCTestCase {
    /// 对齐对象 purge 的目标目录清单(`lib/clean/purge_shared.sh`,提交 ff7aac5a,共 34 项;逐字取自源文件)。
    private let referenceTargets: [String] = [
        "node_modules", "target", "build", "dist", "venv", ".venv", ".pytest_cache", ".mypy_cache",
        ".tox", ".nox", ".ruff_cache", ".gradle", ".terragrunt-cache", "__pycache__", ".next", ".nuxt",
        ".output", "vendor", "bin", "obj", ".turbo", ".parcel-cache", ".dart_tool", ".zig-cache",
        "zig-out", ".angular", ".svelte-kit", ".astro", "coverage", "DerivedData", "Pods", ".cxx",
        ".expo", ".build",
    ]

    private var ruleNames: Set<String> {
        Set(ProjectArtifactRuleTable.builtin.map(\.directoryName))
    }

    /// 正查:对齐对象认的每一种目录,我们都有同名规则。
    func testEveryReferenceTargetHasARule() {
        XCTAssertEqual(referenceTargets.count, 34, "对齐对象的清单是 34 项(提交 ff7aac5a);数字变了 = 它的清单动了,要重新对照")
        XCTAssertEqual(Set(referenceTargets).count, referenceTargets.count, "清单自身没有重复项")
        let missing = referenceTargets.filter { !ruleNames.contains($0) }
        XCTAssertEqual(missing, [], "对齐对象认、我们还不认的目录")
    }

    /// 反查:出处写着「对照对齐对象」的规则,目录名都在它的清单里——没有借它的名义自加。
    func testRulesCreditedToTheReferenceAreOnItsList() {
        let credited = ProjectArtifactRuleTable.builtin.filter { $0.source.contains("对照对齐对象") }
        XCTAssertGreaterThanOrEqual(credited.count, 7, "护栏在空转:补差的规则应该都挂着这个出处")
        let reference = Set(referenceTargets)
        for rule in credited {
            XCTAssertTrue(
                reference.contains(rule.directoryName),
                "规则 \(rule.id) 记的出处是对齐对象,它的清单里没有 \(rule.directoryName)"
            )
        }
    }
}
