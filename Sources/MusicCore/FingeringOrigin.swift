import Foundation

/// Startup likelihood only; never used to reinterpret notes within a phrase.
/// Provenance and held-out errors: Artifacts/v4-phrases/origins.json.
/// Equal note priors, pooled covariance, normalized blank-field study coordinates.
public enum FingeringOrigin {
    private static let centres: [SurfacePoint] = [
        .init(0.296160774995,0.654176871918),
        .init(0.394459865834,0.547209530312),
        .init(0.467620079791,0.467485610972),
        .init(0.540368612888,0.398406638875),
        .init(0.606323018414,0.314840697465),
        .init(0.737607200075,0.218499261827),
        .init(0.672789440204,0.209831744656),
        .init(0.774482006543,0.175241396385),
    ]
    public static func note(at point: SurfacePoint, surface: SurfaceSize, tonic: Int, mode: MusicalMode) -> Int {
        let x = min(1,max(0,0.5+point.x/surface.width))
        let y = min(1,max(0,0.5+point.y/surface.height))
        let xx = 0.023602183722, yy = 0.021095603878, xy = -0.014991514353
        let index = centres.indices.min { a,b in
            func cost(_ i: Int) -> Double {
                let dx = x-centres[i].x, dy = y-centres[i].y
                return yy*dx*dx-2*xy*dx*dy+xx*dy*dy
            }
            return cost(a) < cost(b)
        } ?? 0
        let major = [0,2,4,5,7,9,11,12]
        let offset: Int
        if index == 7 { offset = 12 }
        else if mode.intervals.count == 7 { offset = mode.intervals[index] }
        else { offset = mode.intervals.min(by:{ abs($0-major[index]) < abs($1-major[index]) }) ?? 0 }
        return min(88,max(24,tonic))+offset
    }
}
