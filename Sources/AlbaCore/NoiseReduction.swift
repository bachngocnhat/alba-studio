import CoreImage
import Foundation

/// Smooths flat areas and keeps edges. Color noise is smoothed over a wider area than brightness noise.
enum NoiseReducer {
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    [[stitchable]] float4 noiseEncode(coreimage::sample_t s) {
        float3 v = sign(s.rgb) * pow(abs(s.rgb), float3(1.0f / 2.2f));
        float y = dot(v, float3(0.2126f, 0.7152f, 0.0722f));
        return float4(y, v.r - y, v.b - y, 1.0f);
    }
    [[stitchable]] float4 noiseSquare(coreimage::sample_t s) { return float4(s.rgb * s.rgb, 1.0f); }
    [[stitchable]] float4 noiseSlope(coreimage::sample_t mean, coreimage::sample_t square, float light, float color) {
        float3 v = max(square.rgb - mean.rgb * mean.rgb, 0.0f);
        float3 e = float3(light, color, color);
        return float4(v / (v + e), 1.0f);
    }
    [[stitchable]] float4 noiseOffset(coreimage::sample_t mean, coreimage::sample_t slope) { return float4(mean.rgb * (1.0f - slope.rgb), 1.0f); }
    [[stitchable]] float4 noiseJoin(coreimage::sample_t image, coreimage::sample_t encoded, coreimage::sample_t fineSlope, coreimage::sample_t fineOffset,
                                    coreimage::sample_t wideSlope, coreimage::sample_t wideOffset) {
        float y = fineSlope.r * encoded.r + fineOffset.r;
        float2 c = wideSlope.gb * encoded.gb + wideOffset.gb;
        float r = y + c.x, b = y + c.y;
        float g = (y - 0.2126f * r - 0.0722f * b) / 0.7152f;
        float3 v = float3(r, g, b);
        return float4(sign(v) * pow(abs(v), float3(2.2f)), image.a);
    }
    """
    private static let kernels: [String: CIColorKernel] = {
        let all = (try? CIKernel.kernels(withMetalString: source)) ?? []
        return Dictionary(uniqueKeysWithValues: all.compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } })
    }()
    static var ready: Bool { kernels.count == 5 }

    static func apply(_ image: CIImage, amount: Double, long: CGFloat) -> CIImage {
        let k = kernels, e = image.extent
        guard amount > 0, ready, let encode = k["noiseEncode"], let square = k["noiseSquare"], let slope = k["noiseSlope"], let offset = k["noiseOffset"], let join = k["noiseJoin"],
              let encoded = encode.apply(extent: e, arguments: [image]), let squared = square.apply(extent: e, arguments: [encoded]) else { return image }
        func soft(_ i: CIImage, _ s: Double) -> CIImage { i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: e) }
        // Measured in full size pixels: a small preview has already averaged the noise away.
        let pixel = Double(long) / 6000
        func pass(_ sigma: Double) -> (CIImage, CIImage)? {
            let mean = soft(encoded, sigma), light = pow(0.045 * amount, 2), color = pow(0.07 * amount, 2)
            guard let a = slope.apply(extent: e, arguments: [mean, soft(squared, sigma), light, color]), let b = offset.apply(extent: e, arguments: [mean, a]) else { return nil }
            return (soft(a, sigma * 0.6), soft(b, sigma * 0.6))
        }
        guard let fine = pass(max(2.4 * pixel, 0.3)), let wide = pass(max(7 * pixel, 0.4)) else { return image }
        return join.apply(extent: e, arguments: [image, encoded, fine.0, fine.1, wide.0, wide.1]) ?? image
    }
}
