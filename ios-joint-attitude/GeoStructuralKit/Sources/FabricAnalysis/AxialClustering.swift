import Foundation
import OrientationCore

// Fuzzy c-means for axial data.
//
// ## The one decision the whole algorithm rests on
//
// Poles are axes: `u` and `−u` are the same datum. So neither step of c-means can be
// taken from the textbook unchanged, and — more importantly — the two steps have to agree
// about *what is being minimized*, or the alternating updates are minimizing two different
// objectives and nothing guarantees they converge to anything.
//
// The pairing used here:
//
//     objective   J = Σᵢ Σₖ μᵢₖᵐ · (1 − (uₖ · cᵢ)²)
//     distance    d(u, c) = √(1 − (u · c)²) = sin of the axial angle
//     centroid    principal eigenvector of the weighted orientation tensor
//                 Tᵢ = Σₖ μᵢₖᵐ uₖ uₖᵀ
//
// These are the same objective seen twice: maximizing `Σ μᵐ (u·c)²` over unit `c` *is* the
// principal-eigenvector problem, and it is exactly what minimizing `Σ μᵐ sin²θ` means. The
// tempting alternative — distance `1 − |u·c|`, which is also a perfectly good axial
// dissimilarity — does **not** pair with the tensor step, because the tensor maximizes the
// square. Mixing them gives an algorithm that moves centroids one way and measures
// membership another.
//
// Both halves are sign-blind by construction: `(u·c)²` and `u uᵀ` are unchanged by
// negating either vector. That is the property the tests hammer, because the classic way
// to get joint-set analysis wrong is an arithmetic mean, where `u` and `−u` cancel to zero.

/// Dissimilarity between two axes: the sine of the angle between them, `0...1`.
///
/// Zero for parallel *and* antiparallel, one at 90°. Not a metric on the sphere — it is
/// the chordal distance on the projective plane, which is the space axial data actually
/// live in.
public func axialDissimilarity(_ a: Vector3, _ b: Vector3) -> Double {
    guard let u = a.normalized, let v = b.normalized else { return .nan }
    let cosine = GeoAngle.clamp(u.dot(v), -1, 1)
    return (1 - cosine * cosine).squareRoot()
}

extension SymmetricMatrix3 {

    /// `Σ wₖ uₖ uₖᵀ` — the orientation tensor with a weight per axis.
    ///
    /// Unnormalized on purpose: only its eigenvectors are wanted, and those are unchanged
    /// by a scale factor. Returns `nil` when every weight is zero, because an eigenvector
    /// of the zero matrix means nothing.
    static func weightedOrientationTensor(
        axes: [Vector3],
        weights: [Double]
    ) -> SymmetricMatrix3? {
        guard axes.count == weights.count, !axes.isEmpty else { return nil }

        var m00 = 0.0, m01 = 0.0, m02 = 0.0, m11 = 0.0, m12 = 0.0, m22 = 0.0
        var total = 0.0
        for (axis, weight) in zip(axes, weights) {
            guard weight > 0, let u = axis.normalized else { continue }
            m00 += weight * u.x * u.x
            m01 += weight * u.x * u.y
            m02 += weight * u.x * u.z
            m11 += weight * u.y * u.y
            m12 += weight * u.y * u.z
            m22 += weight * u.z * u.z
            total += weight
        }
        guard total > 0 else { return nil }
        return SymmetricMatrix3(m00: m00, m01: m01, m02: m02, m11: m11, m12: m12, m22: m22)
    }
}

/// One fuzzy partition of a set of axes.
public struct AxialPartition: Equatable, Sendable {

    /// One axis per cluster, each the principal eigenvector of its weighted tensor.
    public let centroids: [Vector3]

    /// `memberships[cluster][axis]`, each column summing to 1.
    public let memberships: [[Double]]

    /// `Σ μᵐ sin²θ` at convergence. Comparable only between runs with the same `k`:
    /// it falls monotonically as clusters are added, which is why choosing `k` needs a
    /// validity index rather than this.
    public let objective: Double

    public let iterations: Int
    public let converged: Bool

    public var clusterCount: Int { centroids.count }

    /// The cluster each axis belongs to most strongly.
    public var hardAssignments: [Int] {
        guard let first = memberships.first else { return [] }
        return (0..<first.count).map { axis in
            var best = 0
            var bestValue = memberships[0][axis]
            for cluster in 1..<memberships.count where memberships[cluster][axis] > bestValue {
                bestValue = memberships[cluster][axis]
                best = cluster
            }
            return best
        }
    }
}

public enum FuzzyAxialClustering {

    public struct Parameters: Equatable, Sendable {

        /// The fuzzifier. 2 is the usual choice; → 1 approaches hard c-means, and large
        /// values smear every datum across every cluster.
        public var fuzziness: Double

        public var maximumIterations: Int

        /// Convergence when no membership moves by more than this.
        public var tolerance: Double

        /// Minimum angle between seed axes, in degrees. Seeds closer than this would make
        /// two clusters start inside one joint set and split it.
        public var minimumSeedSeparation: Double

        public init(
            fuzziness: Double = 2,
            maximumIterations: Int = 200,
            tolerance: Double = 1e-7,
            minimumSeedSeparation: Double = 20
        ) {
            self.fuzziness = max(fuzziness, 1.000_001)
            self.maximumIterations = max(maximumIterations, 1)
            self.tolerance = max(tolerance, 0)
            self.minimumSeedSeparation = max(minimumSeedSeparation, 0)
        }
    }

    /// Partitions `axes` into `clusterCount` fuzzy clusters.
    ///
    /// Deterministic: the seeds come from the data's own density peaks, not from a random
    /// draw. Two runs over the same measurements give the same sets, which matters more
    /// here than it does in most clustering — a geologist who reruns an analysis and gets
    /// different joint sets has no way to tell which answer to report.
    public static func cluster(
        axes: [Vector3],
        clusterCount: Int,
        parameters: Parameters = Parameters(),
        seeds: [Vector3]? = nil
    ) -> AxialPartition? {
        let units = axes.compactMap(\.normalized)
        guard clusterCount >= 1, units.count >= clusterCount else { return nil }

        var centroids = seeds.map { $0.compactMap(\.normalized) }
            ?? densitySeeds(units, clusterCount: clusterCount, parameters: parameters)
        guard centroids.count == clusterCount else { return nil }

        var memberships = [[Double]](
            repeating: [Double](repeating: 0, count: units.count),
            count: clusterCount
        )
        var iterations = 0
        var converged = false

        while iterations < parameters.maximumIterations {
            iterations += 1

            let updated = membership(of: units, to: centroids, fuzziness: parameters.fuzziness)
            var movement = 0.0
            for cluster in 0..<clusterCount {
                for index in 0..<units.count {
                    movement = max(movement, abs(memberships[cluster][index] - updated[cluster][index]))
                }
            }
            memberships = updated

            // Recompute each centroid from its weighted tensor. A cluster that has lost
            // every member keeps its previous axis rather than becoming undefined; the
            // validity index is what rejects a `k` that produces empty clusters.
            for cluster in 0..<clusterCount {
                let weights = memberships[cluster].map { pow($0, parameters.fuzziness) }
                if let tensor = SymmetricMatrix3.weightedOrientationTensor(
                    axes: units,
                    weights: weights
                ), let principal = tensor.eigen().principalVector.normalized {
                    centroids[cluster] = principal
                }
            }

            if movement <= parameters.tolerance {
                converged = true
                break
            }
        }

        // Reported from the final centroids, so it matches what is returned rather than
        // the state one update earlier.
        memberships = membership(of: units, to: centroids, fuzziness: parameters.fuzziness)
        var objective = 0.0
        for cluster in 0..<clusterCount {
            for (index, axis) in units.enumerated() {
                let distance = axialDissimilarity(axis, centroids[cluster])
                objective += pow(memberships[cluster][index], parameters.fuzziness)
                    * distance * distance
            }
        }

        return AxialPartition(
            centroids: centroids.map { $0.upperHemisphereRepresentative ?? $0 },
            memberships: memberships,
            objective: objective,
            iterations: iterations,
            converged: converged
        )
    }

    // MARK: - Steps

    /// The standard fuzzy c-means membership update, with the axial distance.
    ///
    /// `μᵢₖ = 1 / Σⱼ (dᵢₖ / dⱼₖ)^(2/(m−1))`
    ///
    /// An axis lying exactly on a centroid makes every ratio divide by zero. That is not a
    /// degenerate input — it happens whenever a measurement *is* a seed, which the density
    /// seeding guarantees for `k` of them — so it is handled rather than guarded against:
    /// the datum belongs wholly to the clusters it coincides with.
    static func membership(
        of axes: [Vector3],
        to centroids: [Vector3],
        fuzziness: Double
    ) -> [[Double]] {
        let exponent = 2 / (fuzziness - 1)
        var result = [[Double]](
            repeating: [Double](repeating: 0, count: axes.count),
            count: centroids.count
        )

        for (index, axis) in axes.enumerated() {
            let distances = centroids.map { axialDissimilarity(axis, $0) }
            let coincident = distances.indices.filter { distances[$0] <= 1e-12 }

            if !coincident.isEmpty {
                let share = 1 / Double(coincident.count)
                for cluster in coincident { result[cluster][index] = share }
                continue
            }

            let inverse = distances.map { pow(1 / $0, exponent) }
            let total = inverse.reduce(0, +)
            guard total > 0, total.isFinite else {
                let share = 1 / Double(centroids.count)
                for cluster in centroids.indices { result[cluster][index] = share }
                continue
            }
            for cluster in centroids.indices {
                result[cluster][index] = inverse[cluster] / total
            }
        }
        return result
    }

    /// Seeds taken from the data's own density peaks, greedily and with a separation floor.
    ///
    /// Density rather than a random draw or the first `k` measurements: a joint set is a
    /// density peak, so that is where a centroid should start. The separation floor stops
    /// two seeds landing inside one strong set, which would split it and leave a real set
    /// with no seed at all.
    static func densitySeeds(
        _ axes: [Vector3],
        clusterCount: Int,
        parameters: Parameters
    ) -> [Vector3] {
        // Fewer than two axes has no density field; there is also nothing to cluster.
        guard axes.count >= 2 else { return Array(axes.prefix(clusterCount)) }

        // Written out rather than chained. A `map` producing a labelled tuple, followed by
        // a `sorted` whose closure holds a ternary, is the shape that made the compiler
        // give up: "unable to type-check this expression in reasonable time". Every type
        // here is now stated, which also cut the module's build from three minutes.
        struct Ranked {
            let index: Int
            let value: Double
        }
        var ranked: [Ranked] = []
        ranked.reserveCapacity(axes.count)
        for index in axes.indices {
            let value: Double = KambDensity.density(at: axes[index], of: axes) ?? 0
            ranked.append(Ranked(index: index, value: value))
        }
        // Ties broken by index so the result cannot depend on sort stability.
        ranked.sort { (lhs: Ranked, rhs: Ranked) -> Bool in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.index < rhs.index
        }

        var seeds: [Vector3] = []
        var separation = parameters.minimumSeedSeparation

        // Relax the floor rather than return too few seeds: with a tight fabric every axis
        // may be within 20° of the first peak, and returning k−1 seeds would fail the run
        // outright.
        while seeds.count < clusterCount, separation >= 0 {
            seeds = []
            for candidate in ranked {
                let axis = axes[candidate.index]
                let farEnough = seeds.allSatisfy { seed in
                    axis.axialAngle(to: seed) >= separation
                }
                if farEnough { seeds.append(axis) }
                if seeds.count == clusterCount { break }
            }
            if seeds.count == clusterCount { break }
            separation -= 5
        }

        if seeds.count < clusterCount {
            // Last resort: pad from the ranking, duplicates and all. The partition will be
            // poor and the validity index will say so, which is better than no answer.
            for candidate in ranked where seeds.count < clusterCount {
                seeds.append(axes[candidate.index])
            }
        }
        return seeds
    }
}
