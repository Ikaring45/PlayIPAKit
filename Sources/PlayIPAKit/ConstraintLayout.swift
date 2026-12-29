import Foundation

/// Linear constraints in the root coordinate space, one (x,y,w,h) per child.
struct ConstraintLayout {
    struct Rule {
        let first, attribute: Int
        let second: Int?
        let other: Int
        var multiplier: Double = 1
        var constant: Double = 0
        var relation: Int = 0 // -1 for <=, 0 for ==, 1 for >=
    }
    let root: Int
    let children: [Int]
    let rules: [Rule]

    func solve(width: Double, height: Double, frames: [[Double]]) throws -> [[Double]] {
        guard !rules.isEmpty else { return frames }
        let count = children.count * 4
        guard count <= 256, rules.count <= 512, frames.count == children.count else {
            throw Stop("制約またはビューが多すぎます")
        }
        var rows = [[Double]](), limits = [[Double]]()
        let tolerance = 1e-7
        // Attribute coefficients for left/right, top/bottom, leading/trailing,
        // width/height and centerX/centerY, assuming left-to-right layout.
        let coefficients: [[Double]] = [
            [0,0,0,0], [1,0,0,0], [1,0,1,0], [0,1,0,0], [0,1,0,1],
            [1,0,0,0], [1,0,1,0], [0,0,1,0], [0,0,0,1], [1,0,0.5,0], [0,1,0,0.5]
        ]
        for rule in rules {
            var row = [Double](repeating:0,count:count+1)
            row[count] = rule.constant
            func apply(_ id: Int, _ attribute: Int, _ scale: Double) throws {
                guard (1...10).contains(attribute), scale.isFinite else { throw Stop("未対応の制約属性 \(attribute)") }
                let c = coefficients[attribute]
                if id == root {
                    row[count] -= (width*c[2] + height*c[3])*scale
                } else if let i = children.firstIndex(of:id) {
                    for j in 0..<4 { row[4*i+j] += scale*c[j] }
                } else { throw Stop("制約が未対応のビューを参照しています") }
            }
            try apply(rule.first,rule.attribute,1)
            if let second = rule.second { try apply(second,rule.other,-rule.multiplier) }
            switch rule.relation {
            case 0: rows.append(row)
            case -1: limits.append(row)
            case 1: limits.append(row.map { -$0 })
            default: throw Stop("制約の関係が不正です")
            }
        }
        var pivots = [Int]()
        for col in 0..<count where pivots.count < rows.count {
            let r = pivots.count
            guard let best = (r..<rows.count).max(by:{ abs(rows[$0][col]) < abs(rows[$1][col]) }),
                  abs(rows[best][col]) > tolerance else { continue }
            rows.swapAt(r,best)
            let divisor = rows[r][col]
            for i in col...count { rows[r][i] /= divisor }
            let pivot = rows[r]
            for j in rows.indices where j != r {
                let scale = rows[j][col]
                if abs(scale) > tolerance {
                    for k in col...count { rows[j][k] -= scale*pivot[k] }
                }
            }
            pivots.append(col)
        }
        for row in rows.dropFirst(pivots.count) where abs(row[count]) > tolerance {
            throw Stop("必須の Auto Layout 制約が矛盾しています")
        }
        var values = frames.flatMap { $0 }
        guard values.count == count else { throw Stop("ビューの座標が不正です") }
        if !limits.isEmpty {
            // Eliminate equality pivots from each half-space. A correction in
            // the remaining coordinates cannot invalidate a required equality.
            for col in 0..<count where col % 4 >= 2 {
                var nonnegative = [Double](repeating:0,count:count+1)
                nonnegative[col] = -1
                limits.append(nonnegative)
            }
            var bounds = [(terms:[(Int,Double)],rhs:Double,norm:Double)]()
            for var row in limits {
                for (i,col) in pivots.enumerated() {
                    let scale = row[col]
                    if abs(scale) <= tolerance { continue }
                    for j in col...count { row[j] -= scale*rows[i][j] }
                    row[col] = 0
                }
                guard row.allSatisfy({ $0.isFinite }) else { throw Stop("不等式の係数が不正です") }
                var terms = [(Int,Double)](), norm = 0.0
                for j in 0..<count where abs(row[j]) > tolerance {
                    norm += row[j]*row[j]
                    terms.append((j,row[j]))
                }
                if terms.isEmpty {
                    if row[count] < -tolerance { throw Stop("必須の Auto Layout 制約が矛盾しています") }
                } else {
                    bounds.append((terms,row[count],norm))
                }
            }
            // Preserve already feasible frames. Bound work on contradictory
            // or poorly conditioned systems, and verify a full pass at rest.
            var settled = false
            for _ in 0..<128 {
                var changed = false
                for bound in bounds {
                    var excess = -bound.rhs
                    for (index,weight) in bound.terms { excess += weight*values[index] }
                    if excess > tolerance {
                        let scale = excess/bound.norm
                        for (index,weight) in bound.terms { values[index] -= weight*scale }
                        changed = true
                    }
                }
                if !changed { settled = true; break }
            }
            guard settled else { throw Stop("Auto Layout の不等式が収束しません") }
        }
        for (i,col) in pivots.enumerated() {
            var value = rows[i][count]
            for j in 0..<count where j != col { value -= values[j]*rows[i][j] }
            values[col] = value
        }
        guard values.allSatisfy({ $0.isFinite && abs($0)<100000 }) else { throw Stop("制約の計算結果が不正です") }
        return try children.indices.map { i in
            var rect = Array(values[i*4..<i*4+4])
            for axis in 2...3 where rect[axis] < 0 && rect[axis] >= -tolerance { rect[axis] = 0 }
            guard rect[2] >= 0, rect[3] >= 0 else { throw Stop("制約から負のサイズが計算されました") }
            return rect
        }
    }
}
