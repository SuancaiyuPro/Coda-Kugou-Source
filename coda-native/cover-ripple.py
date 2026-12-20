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
        float travel = progress * (2.25 - 0.55 * progress);
        float radius = mix(-edge, farthest + edge, travel);
        float behind = radius - distance;
        float alpha = smoothstep(-edge, edge, behind);
        float wavelength = max(26.0, farthest * 4.0 / max(u.frequency, 5.0));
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
""")
replace_once("""float safeAmplitude = max(fabs(u.amplitude), 0.0001);
        color.rgb += 0.14 * (rippleAmount / safeAmplitude) * color.a;""", """float light = dot(direction, float2(-0.6, -0.8));
        float glint = 0.13 * cos(angle) * envelope + 0.19 * slope * light;
        color.rgb = clamp(color.rgb + glint * min(u.amplitude / 25.0, 1.3) * color.a, float3(0.0), float3(color.a));""")
path.write_text(source)
