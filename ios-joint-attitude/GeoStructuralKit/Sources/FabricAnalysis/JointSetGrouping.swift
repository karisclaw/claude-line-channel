import Foundation
import OrientationCore

// Choosing how many joint sets there are, and reporting them.
//
// The number of sets is the part a geologist will argue with, so it is the part that has
// to be defensible. The clustering objective cannot choose it: `Σ μᵐ sin²θ` falls
// monotonically as clusters are added and reaches zero when every datum is its own set.
// Two indices that do not share that flaw are computed instead, and both are reported, so
// a disagreement between them is visible rather than hidden behind one number.

/// One joint set.
public struct JointSet: Equatable, Sendable {

    public let id: UUID

    /// The set's mean pole, from the weighted orientation tensor.
    public let pole: Vector3

    /// Indices into the input, for the axes this set owns outright.
    public let memberIndices: [Int]

    /// Membership of every input axis in this set, `0...1`.
    public let memberships: [Double]

    /// Kamb density at the mean pole, in σ. A set whose own peak is near 1σ is not
    /// distinguishable from a uniform fabric, however tidy the clustering made it look.
    public let peakDensitySigma: Double?

    /// The plane whose pole this is.
    public var plane: PlaneOrientation? { PlaneOrientation(measuredNormal: pole) }

    public var count: Int { memberIndices.count }

    /// Mean axial angle from the set's members to its mean pole, in degrees.
    public let meanAngularDeviation: Double
}

/// A grouping, with the evidence for how many sets it has.
public struct JointSetGrouping: Equatable, Sendable {

    public let sets: [JointSet]
    public let partition: AxialPartition

    /// Mean axial silhouette, `−1...1`. Higher is better; below about 0.25 the sets are
    /// not separated by the data.
    public let silhouette: Double

    /// Davies–Bouldin index. **Lower** is better, and it has no upper bound, so it is
    /// useful for comparing candidate `k` values and meaningless on its own.
    public let daviesBouldin: Double

    /// What each candidate `k` scored, so the choice can be seen rather than trusted.
    public let candidateScores: [CandidateScore]

    /// One candidate set count and what it scored.
    ///
    /// A named struct rather than a tuple: a tuple in a public API gets no synthesized
    /// `Equatable` and no `Codable`, and this has to survive being written into a report.
    public struct CandidateScore: Equatable, Sendable, Codable {

        public let clusterCount: Int
        public let silhouette: Double
        public let daviesBouldin: Double

        public init(clusterCount: Int, silhouette: Double, daviesBouldin: Double) {
            self.clusterCount = clusterCount
            self.silhouette = silhouette
            self.daviesBouldin = daviesBouldin
        }
    }
}

public enum ClusterValidity {

    /// Mean silhouette over all axes, using the axial dissimilarity throughout.
    ///
    /// `s = (b − a) / max(a, b)`, where `a` is the mean distance to the datum's own
    /// cluster and `b` the smallest mean distance to any other. Undefined for one cluster
    /// — there is no `b` — and reported as 0 there rather than as a score that would make
    /// `k = 1` win by default.
    public static func silhouette(axes: [Vector3], assignments: [Int], clusterCount: Int) -> Double {
        guard clusterCount > 1, axes.count == assignments.count, !axes.isEmpty else { return 0 }

        var members = [[Int]](repeating: [], count: clusterCount)
        for (index, cluster) in assignments.enumerated() where cluster < clusterCount {
            members[cluster].append(index)
        }

        var total = 0.0
        var counted = 0
        for (index, axis) in axes.enumerated() {
            let own = assignments[index]
            // A cluster of one has no within-cluster distance to speak of; by convention
            // its silhouette is 0, which neither rewards nor punishes the split.
            guard members[own].count > 1 else { counted += 1; continue }

            let a = members[own]
                .filter { $0 != index }
                .map { axialDissimilarity(axis, axes[$0]) }
                .reduce(0, +) / Double(members[own].count - 1)

            var b = Double.infinity
            for cluster in 0..<clusterCount where cluster != own && !members[cluster].isEmpty {
                let mean = members[cluster]
                    .map { axialDissimilarity(axis, axes[$0]) }
                    .reduce(0, +) / Double(members[cluster].count)
                b = min(b, mean)
            }
            guard b.isFinite else { counted += 1; continue }

            let denominator = max(a, b)
            total += denominator > 0 ? (b - a) / denominator : 0
            counted += 1
        }
        return counted > 0 ? total / Double(counted) : 0
    }

    /// Davies–Bouldin, with the axial dissimilarity for both the spread and the
    /// separation. Lower is better.
    ///
    /// Returns `.infinity` when two centroids coincide — which is what an over-split `k`
    /// produces — so such a `k` loses to every other rather than dividing by zero.
    public static func daviesBouldin(
        axes: [Vector3],
        assignments: [Int],
        centroids: [Vector3]
    ) -> Double {
        let clusterCount = centroids.count
        guard clusterCount > 1, axes.count == assignments.count else { return .infinity }

        var spread = [Double](repeating: 0, count: clusterCount)
        var counts = [Int](repeating: 0, count: clusterCount)
        for (index, cluster) in assignments.enumerated() where cluster < clusterCount {
            spread[cluster] += axialDissimilarity(axes[index], centroids[cluster])
            counts[cluster] += 1
        }
        for cluster in 0..<clusterCount where counts[cluster] > 0 {
            spread[cluster] /= Double(counts[cluster])
        }

        var total = 0.0
        for i in 0..<clusterCount {
            var worst = 0.0
            for j in 0..<clusterCount where j != i {
                let separation = axialDissimilarity(centroids[i], centroids[j])
                guard separation > 1e-12 else { return .infinity }
                worst = max(worst, (spread[i] + spread[j]) / separation)
            }
            total += worst
        }
        return total / Double(clusterCount)
    }
}

public enum JointSetAnalysis {

    public struct Options: Equatable, Sendable {

        /// The range of set counts to try.
        ///
        /// Two to six by default. One is excluded because the silhouette cannot score it,
        /// and a single-set fabric is better reported by its density peak than by a
        /// clustering; above six, sets in ordinary outcrop data are not separable.
        public var clusterCounts: ClosedRange<Int>

        public var clustering: FuzzyAxialClustering.Parameters

        /// Mean silhouette below which the grouping is reported but marked as weak.
        public var weakSilhouette: Double

        public init(
            clusterCounts: ClosedRange<Int> = 2...6,
            clustering: FuzzyAxialClustering.Parameters = .init(),
            weakSilhouette: Double = 0.25
        ) {
            self.clusterCounts = clusterCounts
            self.clustering = clustering
            self.weakSilhouette = weakSilhouette
        }
    }

    /// Groups poles into joint sets, choosing the number of sets by silhouette.
    ///
    /// Davies–Bouldin is computed for every candidate and reported alongside, but it does
    /// not get a vote: the two indices disagree often enough that averaging them would
    /// hide the disagreement, and the silhouette is the one whose scale means something
    /// absolute — a mean below about 0.25 says the data do not support the split at all,
    /// whatever the best `k` turned out to be.
    public static func group(
        poles: [Vector3],
        options: Options = Options(),
        identifiers: () -> UUID = { UUID() }
    ) -> JointSetGrouping? {
        let units = poles.compactMap(\.normalized)
        guard units.count >= 2 else { return nil }

        let upper = min(options.clusterCounts.upperBound, units.count)
        let lower = max(options.clusterCounts.lowerBound, 2)
        guard lower <= upper else { return nil }

        var best: (partition: AxialPartition, silhouette: Double, daviesBouldin: Double)?
        var scores: [JointSetGrouping.CandidateScore] = []

        for k in lower...upper {
            guard let partition = FuzzyAxialClustering.cluster(
                axes: units,
                clusterCount: k,
                parameters: options.clustering
            ) else { continue }

            let assignments = partition.hardAssignments
            let silhouette = ClusterValidity.silhouette(
                axes: units, assignments: assignments, clusterCount: k
            )
            let daviesBouldin = ClusterValidity.daviesBouldin(
                axes: units, assignments: assignments, centroids: partition.centroids
            )
            scores.append(
                JointSetGrouping.CandidateScore(
                    clusterCount: k, silhouette: silhouette, daviesBouldin: daviesBouldin
                )
            )

            if best == nil || silhouette > best!.silhouette {
                best = (partition, silhouette, daviesBouldin)
            }
        }

        guard let chosen = best else { return nil }
        let assignments = chosen.partition.hardAssignments

        var sets: [JointSet] = []
        for cluster in 0..<chosen.partition.clusterCount {
            let indices = assignments.indices.filter { assignments[$0] == cluster }
            let pole = chosen.partition.centroids[cluster]
            let deviations = indices.map { units[$0].axialAngle(to: pole) }
            sets.append(
                JointSet(
                    id: identifiers(),
                    pole: pole,
                    memberIndices: indices,
                    memberships: chosen.partition.memberships[cluster],
                    peakDensitySigma: KambDensity.density(at: pole, of: units),
                    meanAngularDeviation: deviations.isEmpty
                        ? 0
                        : deviations.reduce(0, +) / Double(deviations.count)
                )
            )
        }

        // Largest first: the set a reader wants named first is the one with the most
        // measurements in it.
        sets.sort { lhs, rhs in
            lhs.count == rhs.count ? lhs.meanAngularDeviation < rhs.meanAngularDeviation
                                   : lhs.count > rhs.count
        }

        return JointSetGrouping(
            sets: sets,
            partition: chosen.partition,
            silhouette: chosen.silhouette,
            daviesBouldin: chosen.daviesBouldin,
            candidateScores: scores
        )
    }
}
