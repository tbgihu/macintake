import Testing
@testable import MacintakeCore

private let wh: Int64 = 3_600_000

@Suite struct ComparisonTests {
    private func of(_ phrase: String) -> Comparison { Comparison.all.first { $0.phrase == phrase }! }
    private func whs(_ phrase: String) -> Double { Double(of(phrase).unit) / Double(wh) }

    @Test func unitsMatchTheirFigures() {
        #expect(abs(whs("walking up # floors") - 2.464) < 0.001)
        #expect(abs(whs("climbing Mount Everest") - 22_922.2) < 0.1)
        #expect(abs(whs("boiling # litres of water") - 93.02) < 0.01)
        #expect(abs(whs("# days of a person’s food") - 2_324.4) < 0.1)
        #expect(whs("driving an electric car across the USA") == 720_960)
        #expect(abs(whs("powering a home for # days") - 28_747) < 1)
        #expect(abs(whs("# kg of TNT") - 1_162.2) < 0.1)
        #expect(abs(whs("running the Hoover Dam for # seconds") - 577_778) < 1)
    }

    @Test func phrases() {
        #expect(of("boiling # litres of water").text(1_060 * wh) == "boiling 11 litres of water")
        #expect(of("climbing Mount Everest").text(23_000 * wh) == "climbing Mount Everest")
        #expect(of("climbing Mount Everest").text(46_000 * wh) == "climbing Mount Everest twice")
        #expect(of("climbing Mount Everest").text(70_000 * wh) == "climbing Mount Everest 3 times")
    }

    /// Where one thing hands over to the next of its kind, they meet without a gap or an overlap.
    @Test func handOvers() {
        for (small, large) in [("walking up # floors", "climbing the Eiffel Tower"),
                               ("climbing the Eiffel Tower", "climbing Mount Everest"),
                               ("driving an electric car # km", "driving an electric car across the USA"),
                               ("driving an electric car across the USA", "driving an electric car around the world"),
                               ("powering a home for # hours", "powering a home for # days")] {
            let a = of(small), b = of(large)
            #expect(abs(a.range.upperBound * Double(a.unit) - b.range.lowerBound * Double(b.unit)) / Double(b.unit) < 0.01,
                    "\(small) to \(large)")
        }
    }

    @Test func tooLittleForAny() {
        #expect(Comparison.pick(4 * wh, seed: 0) == nil)
    }

    @Test func pickReadsWell() {
        var total = 5 * wh
        while total < 100_000_000 * wh {
            for seed in UInt64(0)..<20 {
                let pick = Comparison.pick(total, seed: seed)
                #expect(pick.map { $0.range.contains($0.count(total)) } == true)
            }
            total = total * 3 / 2
        }
    }

    @Test func steadyForASeedAndVariedAcrossThem() {
        #expect(Comparison.pick(5_000 * wh, seed: 7) == Comparison.pick(5_000 * wh, seed: 7))
        #expect(Set((UInt64(0)..<30).compactMap { Comparison.pick(5_000 * wh, seed: $0)?.phrase }).count > 3)
    }
}
