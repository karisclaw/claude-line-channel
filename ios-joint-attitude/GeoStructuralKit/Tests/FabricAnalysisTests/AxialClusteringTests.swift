import XCTest
import OrientationCore
@testable import FabricAnalysis

/// Axes scattered about a plane's pole, deterministically.
///
/// A golden-angle spiral inside a cone, so the scatter is even and repeatable: a
/// pseudo-random cluster would make every test here depend on a seed, and a flaky
/// clustering test teaches nothing.
private func cluster(
    about plane: PlaneOrientation,
    spreadDegrees: Double,
    count: Int
) -> [Vector3] {
    let axis = plane.upwardNormal
    let reference = abs(axis.x) < 0.9 ? Vector3(1, 0, 0) : Vector3(0, 1, 0)
    let u = reference.cross(axis).normalized!
    let v = axis.cross(u)
    let golden = Double.pi * (3 - 5.0.squareRoot())

    return (0..<count).map { index in
        // √ so the points fill the cone by area rather than crowding its rim.
        let fraction = (Double(index) + 0.5) / Double(count)
        let theta = GeoAngle.radians(fromDegrees: spreadDegrees) * fraction.squareRoot()
        let phi = golden * Double(index)
        // Broken into named steps for the same reason as the seeding above: three long
        // arithmetic expressions inside one initializer call is enough to stall the
        // type-checker.
        let along: Double = cos(theta)
        let across: Double = sin(theta)
        let cosPhi: Double = cos(phi)
        let sinPhi: Double = sin(phi)
        let x: Double = axis.x * along + (u.x * cosPhi + v.x * sinPhi) * across
        let y: Double = axis.y * along + (u.y * cosPhi + v.y * sinPhi) * across
        let z: Double = axis.z * along + (u.z * cosPhi + v.z * sinPhi) * across
        return Vector3(x, y, z).normalized!
    }
}

/// Counter-based ids, so a grouping can be compared across runs.
private func sequentialIdentifiers() -> () -> UUID {
    var next = 0
    return {
        next += 1
        return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", next))!
    }
}

final class AxialDissimilarityTests: XCTestCase {

    /// Zero for parallel **and** antiparallel. This is the whole reason the function
    /// exists rather than an angle.
    func testParallelAndAntiparallelAreBothZero() {
        let axis = PlaneOrientation(dip: 42, dipDirection: 137).upwardNormal
        XCTAssertEqual(axialDissimilarity(axis, axis), 0, accuracy: 1e-12)
        XCTAssertEqual(axialDissimilarity(axis, -axis), 0, accuracy: 1e-12)
    }

    func testItIsTheSineOfTheAxialAngle() {
        for degrees in [0.0, 10, 30, 45, 60, 90, 120, 170, 180] {
            let a = Vector3(1, 0, 0)
            let radians = GeoAngle.radians(fromDegrees: degrees)
            let b = Vector3(cos(radians), sin(radians), 0)
            XCTAssertEqual(
                axialDissimilarity(a, b),
                abs(sin(radians)),
                accuracy: 1e-12,
                "at \(degrees)°"
            )
        }
    }

    func testPerpendicularIsOne() {
        XCTAssertEqual(axialDissimilarity(Vector3(1, 0, 0), Vector3(0, 1, 0)), 1, accuracy: 1e-12)
    }
}

final class WeightedOrientationTensorTests: XCTestCase {

    /// Negating any axis must leave the tensor bit-identical, because `u uᵀ = (−u)(−u)ᵀ`.
    /// If this ever failed, every mean pole in the app would depend on which way round a
    /// measurement happened to be stored.
    func testFlippingAxesChangesNothing() {
        let axes = cluster(
            about: PlaneOrientation(dip: 55, dipDirection: 210),
            spreadDegrees: 18,
            count: 40
        )
        let weights = (0..<axes.count).map { 0.5 + Double($0 % 7) / 10 }
        let flipped = axes.enumerated().map { $0.offset % 3 == 0 ? -$0.element : $0.element }

        let a = SymmetricMatrix3.weightedOrientationTensor(axes: axes, weights: weights)
        let b = SymmetricMatrix3.weightedOrientationTensor(axes: flipped, weights: weights)
        XCTAssertEqual(a, b)
    }

    func testZeroWeightsHaveNoTensor() {
        let axes = [Vector3(1, 0, 0), Vector3(0, 1, 0)]
        XCTAssertNil(
            SymmetricMatrix3.weightedOrientationTensor(axes: axes, weights: [0, 0])
        )
        XCTAssertNil(
            SymmetricMatrix3.weightedOrientationTensor(axes: axes, weights: [1])
        )
    }

    /// The weight has to actually weigh: a tensor dominated by one axis must have its
    /// principal vector there.
    func testWeightPullsTheMean() {
        let north = Vector3(1, 0, 0)
        let west = Vector3(0, 1, 0)
        let tensor = SymmetricMatrix3.weightedOrientationTensor(
            axes: [north, west], weights: [100, 1]
        )
        let principal = tensor!.eigen().principalVector
        XCTAssertEqual(principal.axialAngle(to: north), 0, accuracy: 1e-6)
    }
}

final class FuzzyAxialClusteringTests: XCTestCase {

    /// Three sets, well separated, recovered as three sets with the right poles.
    func testThreeSeparatedSetsAreRecovered() {
        let planes = [
            PlaneOrientation(dip: 80, dipDirection: 30),
            PlaneOrientation(dip: 75, dipDirection: 150),
            PlaneOrientation(dip: 20, dipDirection: 270)
        ]
        let axes = planes.flatMap { cluster(about: $0, spreadDegrees: 12, count: 30) }

        let partition = FuzzyAxialClustering.cluster(axes: axes, clusterCount: 3)
        XCTAssertNotNil(partition)
        guard let partition else { return }
        XCTAssertTrue(partition.converged, "a clean three-set fabric should converge")

        // Each true pole must be matched by some centroid, within the scatter.
        for plane in planes {
            let closest = partition.centroids
                .map { $0.axialAngle(to: plane.upwardNormal) }
                .min() ?? .infinity
            XCTAssertLessThan(closest, 5, "no centroid found \(plane.dip)/\(plane.dipDirection)")
        }
    }

    /// **The test that matters.** An axis and its opposite are one datum, so flipping any
    /// subset of the input must change nothing at all — not the centroids, not the
    /// memberships, not the objective. An arithmetic mean anywhere in the pipeline makes
    /// this fail immediately, because `u` and `−u` cancel.
    func testFlippingHalfTheInputChangesNothing() {
        let axes = [
            PlaneOrientation(dip: 80, dipDirection: 30),
            PlaneOrientation(dip: 70, dipDirection: 160),
            PlaneOrientation(dip: 25, dipDirection: 280)
        ].flatMap { cluster(about: $0, spreadDegrees: 14, count: 25) }

        let flipped = axes.enumerated().map { $0.offset % 2 == 0 ? -$0.element : $0.element }

        let a = FuzzyAxialClustering.cluster(axes: axes, clusterCount: 3)
        let b = FuzzyAxialClustering.cluster(axes: flipped, clusterCount: 3)
        XCTAssertNotNil(a)
        XCTAssertEqual(a, b)
    }

    /// Two runs over the same data give the same answer. The seeds come from density
    /// peaks, not a random draw, precisely so that a geologist who reruns an analysis
    /// cannot get a different set of joint sets.
    func testTheResultIsDeterministic() {
        let axes = [
            PlaneOrientation(dip: 60, dipDirection: 45),
            PlaneOrientation(dip: 85, dipDirection: 300)
        ].flatMap { cluster(about: $0, spreadDegrees: 16, count: 40) }

        XCTAssertEqual(
            FuzzyAxialClustering.cluster(axes: axes, clusterCount: 2),
            FuzzyAxialClustering.cluster(axes: axes, clusterCount: 2)
        )
    }

    /// Memberships are a partition: every axis's shares sum to one.
    func testMembershipsSumToOnePerAxis() {
        let axes = [
            PlaneOrientation(dip: 70, dipDirection: 20),
            PlaneOrientation(dip: 40, dipDirection: 200)
        ].flatMap { cluster(about: $0, spreadDegrees: 20, count: 30) }

        guard let partition = FuzzyAxialClustering.cluster(axes: axes, clusterCount: 3) else {
            return XCTFail("no partition")
        }
        for axis in 0..<axes.count {
            let total = (0..<3).map { partition.memberships[$0][axis] }.reduce(0, +)
            XCTAssertEqual(total, 1, accuracy: 1e-9, "axis \(axis)")
        }
    }

    /// An axis sitting exactly on a centroid divides by zero in the membership update.
    /// That is not an edge case to guard against — density seeding guarantees `k` of the
    /// measurements *are* centroids on the first iteration.
    func testAnAxisCoincidingWithACentroidIsHandled() {
        let axes = [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]
        let memberships = FuzzyAxialClustering.membership(
            of: axes,
            to: [Vector3(1, 0, 0), Vector3(0, 1, 0)],
            fuzziness: 2
        )
        XCTAssertEqual(memberships[0][0], 1, accuracy: 1e-12)
        XCTAssertEqual(memberships[1][0], 0, accuracy: 1e-12)
        XCTAssertEqual(memberships[0][1], 0, accuracy: 1e-12)
        XCTAssertEqual(memberships[1][1], 1, accuracy: 1e-12)
        // The third axis is 90° from both, so it is shared equally.
        XCTAssertEqual(memberships[0][2], 0.5, accuracy: 1e-9)
        XCTAssertEqual(memberships[1][2], 0.5, accuracy: 1e-9)
    }

    func testTooFewAxesHaveNoPartition() {
        XCTAssertNil(FuzzyAxialClustering.cluster(axes: [Vector3(1, 0, 0)], clusterCount: 2))
        XCTAssertNil(FuzzyAxialClustering.cluster(axes: [], clusterCount: 1))
    }
}

final class ClusterValidityTests: XCTestCase {

    /// One cluster scores 0, not 1. Otherwise `k = 1` would win every selection by
    /// default and no fabric would ever be reported as having sets.
    func testOneClusterScoresZero() {
        let axes = cluster(
            about: PlaneOrientation(dip: 50, dipDirection: 100),
            spreadDegrees: 10,
            count: 20
        )
        XCTAssertEqual(
            ClusterValidity.silhouette(
                axes: axes, assignments: Array(repeating: 0, count: axes.count), clusterCount: 1
            ),
            0
        )
    }

    /// Well-separated sets score high, overlapping ones low. The absolute numbers are not
    /// pinned — only the ordering, which is what the index is for.
    func testSeparationRaisesTheSilhouette() {
        func score(separationDegrees: Double) -> Double {
            let a = cluster(
                about: PlaneOrientation(dip: 60, dipDirection: 0),
                spreadDegrees: 10, count: 30
            )
            let b = cluster(
                about: PlaneOrientation(dip: 60, dipDirection: separationDegrees),
                spreadDegrees: 10, count: 30
            )
            let axes = a + b
            let assignments = Array(repeating: 0, count: a.count)
                + Array(repeating: 1, count: b.count)
            return ClusterValidity.silhouette(
                axes: axes, assignments: assignments, clusterCount: 2
            )
        }
        XCTAssertGreaterThan(score(separationDegrees: 90), score(separationDegrees: 25))
    }

    /// Coincident centroids are what an over-split `k` produces, and dividing by their
    /// separation would be a division by zero. Infinity makes that `k` lose instead.
    func testCoincidentCentroidsAreInfinitelyBad() {
        let axes = [Vector3(1, 0, 0), Vector3(0, 1, 0)]
        XCTAssertEqual(
            ClusterValidity.daviesBouldin(
                axes: axes,
                assignments: [0, 1],
                centroids: [Vector3(1, 0, 0), Vector3(1, 0, 0)]
            ),
            .infinity
        )
    }
}

final class JointSetAnalysisTests: XCTestCase {

    /// Three planted sets, and the chosen `k` should be three.
    func testTheNumberOfSetsIsFound() {
        let planes = [
            PlaneOrientation(dip: 85, dipDirection: 10),
            PlaneOrientation(dip: 80, dipDirection: 100),
            PlaneOrientation(dip: 15, dipDirection: 250)
        ]
        let poles = planes.flatMap { cluster(about: $0, spreadDegrees: 10, count: 40) }

        guard let grouping = JointSetAnalysis.group(
            poles: poles, identifiers: sequentialIdentifiers()
        ) else { return XCTFail("no grouping") }

        XCTAssertEqual(grouping.sets.count, 3)
        XCTAssertGreaterThan(grouping.silhouette, 0.5, "three clean sets should score well")
        // Every candidate tried is reported, so the choice can be inspected.
        XCTAssertEqual(grouping.candidateScores.map(\.clusterCount), [2, 3, 4, 5, 6])
        XCTAssertEqual(
            grouping.candidateScores.max(by: { $0.silhouette < $1.silhouette })?.clusterCount,
            3
        )
    }

    /// The sets partition the input: every pole belongs to exactly one.
    func testEveryPoleIsInExactlyOneSet() {
        let poles = [
            PlaneOrientation(dip: 70, dipDirection: 40),
            PlaneOrientation(dip: 60, dipDirection: 190)
        ].flatMap { cluster(about: $0, spreadDegrees: 15, count: 30) }

        guard let grouping = JointSetAnalysis.group(
            poles: poles, identifiers: sequentialIdentifiers()
        ) else { return XCTFail("no grouping") }

        let assigned = grouping.sets.flatMap(\.memberIndices).sorted()
        XCTAssertEqual(assigned, Array(0..<poles.count))
    }

    /// Flipping input poles must not change the geology that comes out.
    ///
    /// Compared on the attitudes rather than the raw structs, because the set *ids* are
    /// fresh UUIDs on each call and the member indices follow the input order.
    func testFlippingPolesDoesNotChangeTheSets() {
        let poles = [
            PlaneOrientation(dip: 82, dipDirection: 25),
            PlaneOrientation(dip: 74, dipDirection: 140),
            PlaneOrientation(dip: 30, dipDirection: 300)
        ].flatMap { cluster(about: $0, spreadDegrees: 12, count: 30) }
        let flipped = poles.enumerated().map { $0.offset % 2 == 0 ? -$0.element : $0.element }

        let a = JointSetAnalysis.group(poles: poles, identifiers: sequentialIdentifiers())
        let b = JointSetAnalysis.group(poles: flipped, identifiers: sequentialIdentifiers())
        XCTAssertNotNil(a)
        XCTAssertEqual(a?.sets.count, b?.sets.count)
        XCTAssertEqual(a?.partition, b?.partition)
        for (left, right) in zip(a?.sets ?? [], b?.sets ?? []) {
            XCTAssertEqual(left.pole.axialAngle(to: right.pole), 0, accuracy: 1e-9)
            XCTAssertEqual(left.memberIndices, right.memberIndices)
        }
    }

    /// Largest set first, because that is the one a reader wants named first.
    func testSetsAreOrderedByCount() {
        let poles = cluster(
            about: PlaneOrientation(dip: 80, dipDirection: 20), spreadDegrees: 8, count: 60
        ) + cluster(
            about: PlaneOrientation(dip: 70, dipDirection: 140), spreadDegrees: 8, count: 20
        )

        guard let grouping = JointSetAnalysis.group(
            poles: poles, identifiers: sequentialIdentifiers()
        ) else { return XCTFail("no grouping") }

        let counts = grouping.sets.map(\.count)
        XCTAssertEqual(counts, counts.sorted(by: >))
    }

    /// A uniform fabric has no sets to find. The clustering will still partition it —
    /// that is what clustering does — so the silhouette has to be what says so.
    func testAUniformFabricScoresBadly() {
        let poles = UniformAxialSample.axes(count: 200)
        guard let grouping = JointSetAnalysis.group(
            poles: poles, identifiers: sequentialIdentifiers()
        ) else { return XCTFail("no grouping") }

        XCTAssertLessThan(
            grouping.silhouette,
            0.45,
            "a uniform fabric must not look like well-separated sets"
        )
    }

    func testTooFewPolesHaveNoGrouping() {
        XCTAssertNil(JointSetAnalysis.group(poles: [Vector3(1, 0, 0)]))
    }
}
