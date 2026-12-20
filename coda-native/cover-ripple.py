"""Apply only the player cover shader changes after upstream composition."""
from pathlib import Path
import sys

path = Path(sys.argv[1]) / 'Sources/Coda/Features/Player/RippleCoverTransition.swift'
source = path.read_text()
def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise ValueError('Unexpected ripple shader revision')
    source = source.replace(old, new)

replace_once("""        float radius = mix(-edge, farthest + edge, progress * (1.35 - 0.35 * progress));
        float behind = radius - distance;
        float alpha = smoothstep(-edge, edge, behind);
        float phase = max(behind, 0.0) / farthest;
        float wave = sin(u.frequency * phase) * exp(-u.decay * 2.2 * phase);
        float settle = 1.0 - smoothstep(0.72, 1.0, progress);
        float rippleAmount = u.amplitude * 0.48 * wave * settle;
        float2 direction = delta / max(distance, 1.0);
""", """        // The leading crest reveals the cover. Shorter waves follow it.
        bool soft = u.coverStyle < 0.5;
        bool glass = u.coverStyle > 1.5;
        if (soft) edge *= 2.2;
        float travel = soft ? progress * (1.92 - 0.6 * progress)
                            : progress * (2.25 - 0.55 * progress);
        float radius = mix(-edge, farthest + edge, travel);
        float behind = radius - distance;
        float alpha = smoothstep(-edge, edge, behind);
        float wavelength = max(26.0, farthest * 4.0 / max(u.frequency, 5.0));
        if (soft) wavelength *= 1.65;
        if (glass) wavelength *= 1.35;
        float cycles = max(0.0, behind + edge) / wavelength;
        float angle = 6.2831853 * cycles * (1.0 + 0.035 * cycles);
        float2 direction = delta / max(distance, 1.0);
        float envelope = exp(-0.125 * u.decay * cycles)
                       * rsqrt(1.0 + 1.8 * distance / farthest)
                       * smoothstep(0.0, 0.32 * wavelength, distance)
                       * smoothstep(0.0, 0.12, cycles)
                       * (1.0 - smoothstep(0.66, 1.0, progress));
        float slope = sin(angle) * envelope;
        float rippleAmount = min(0.72 * u.amplitude, 0.42 * wavelength) * slope;
        float lens = 0.0;
        if (soft) {
            rippleAmount *= 0.26 * exp(-0.65 * cycles);
        } else if (glass) {
            float rim = (behind - edge * 0.25) / (0.37 * wavelength);
            lens = exp(-rim * rim) * smoothstep(0.0, 0.09, progress)
                 * smoothstep(0.0, 0.35 * wavelength, distance)
                 * (1.0 - smoothstep(0.70, 1.0, progress));
            rippleAmount = 0.65 * rippleAmount
                         + min(2.0 * u.amplitude, 0.85 * wavelength) * lens * tanh(2.5 * rim);
        }
""")
replace_once("""float safeAmplitude = max(fabs(u.amplitude), 0.0001);
        color.rgb += 0.14 * (rippleAmount / safeAmplitude) * color.a;""", """float light = dot(direction, float2(-0.6, -0.8));
        float glint = 0.13 * cos(angle) * envelope + 0.19 * slope * light;
        if (soft) glint *= 0.18 * exp(-0.65 * cycles);
        if (glass) glint = 0.55 * glint + lens * (0.32 * light + 0.14 * lens);
        color.rgb = clamp(color.rgb + glint * min(u.amplitude / 25.0, 1.3) * color.a, float3(0.0), float3(color.a));""")
# Keep the Swift and Metal layouts aligned.
replace_once('var revealFeather: CGFloat = 100', 'var revealFeather: CGFloat = 100\n    var coverStyle: Float = 1')
replace_once('var newAspect: Float', 'var newAspect: Float\n        var coverStyle: Float')
replace_once('float newAspect;', 'float newAspect;\n        float coverStyle;')
replace_once('Float(max(toTexture.height, 1)))', 'Float(max(toTexture.height, 1)),\n            coverStyle: tuning.coverStyle)')
path.write_text(source)
