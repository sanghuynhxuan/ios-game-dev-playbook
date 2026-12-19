# 11. Cookbook: materials, light and tone mapping

Everything here is reproduced by [`samples/render-demos/render.py`](../samples/render-demos/render.py) (numpy + Pillow, no GPU), so you can change a number and see the result. The same maths goes into a Metal fragment function.

## 11.1 Eight materials on one sphere

![Eight materials](../assets/img/materials.png)

Same sphere, same light, same ACES tone map. Only the shading model changes.

| Material | What makes it read | Cost | Typical use |
|---|---|---|---|
| Lambert | `max(0, N.L)` only | lowest | distant props, flat stylised worlds |
| Blinn-Phong | Lambert plus `pow(N.H, shininess)` | low | cheap highlight, plastic look |
| PBR metal ("gold") | specular colour is the albedo, no diffuse, strong Fresnel, reflects the environment | medium | coins, armour, trim |
| PBR dielectric ("ceramic") | 4% specular, tinted diffuse, tight highlight, Fresnel edge | medium | glossy toys, tiles |
| PBR rough ("rubber") | roughness 0.85 spreads the highlight into a faint haze | medium | tyres, grips |
| Sheen ("velvet") | brightens at **grazing** angles, wrap lighting, no hard highlight | low | cloth, fur, plush |
| Wrap + back light ("ice") | light leaks through to the viewer side, strong Fresnel reflection | low | ice, wax, jelly, skin |
| Toon | 3 hard bands from `N.L`, rim from `1 - N.V`, outline | lowest | cartoon looks, readable at small size |

Rules of thumb that fell out of building this:

- **Metals have no diffuse.** If gold looks like yellow plastic, you left diffuse on. If it looks grey-olive (my first render did), the environment it reflects is too blue: metals multiply the environment by their own colour, so a blue sky makes yellow metal green-grey. Give metals a bright neutral studio environment, not a saturated sky.
- **Roughness is the most expressive slider.** Same colour, roughness 0.12 versus 0.85 is glass-glaze versus rubber.
- **Fresnel is what makes an object sit in the world.** Without the bright rim at grazing angles, everything looks pasted on.
- Stylised does not mean unlit: toon still needs a terminator (where light ends) and a rim, or the shape goes flat.

## 11.2 Why you tone map, and which one

![Tone mapping](../assets/img/tonemap.png)

One saturated orange emitter whose intensity rises from 0.2 to 8 (left to right).

- **Hard clip** turns orange into yellow, then white. The hue drifts because channels clip one after another (red first, then green). This is the "cheap bloom" look and also why fire often looks wrong.
- **Reinhard** never clips but washes everything toward grey-beige. Safe, dull.
- **ACES filmic** keeps contrast and rolls highlights off toward warm white. Good default for realistic and semi-realistic games. Still desaturates very bright colours, which is what the eye expects from a hot light.
- **Hue-preserving cap** (scale the whole colour by its largest channel) keeps the exact colour at any intensity. Use it for stylised games where a "red" hit flash must stay red.

Do tone mapping **once**, at the end of the frame, in linear space. Tone mapping per material and again in post is the usual reason a bright effect looks burnt.

## 11.3 Light falloff and why games window it

![Falloff](../assets/img/falloff.png)

- **Inverse square** is physically right but never reaches zero, so every light touches every pixel. Expensive and impossible to cull.
- **Windowed inverse square** multiplies by a smooth window that reaches exactly zero at the light's range. Looks nearly the same near the light and lets you cull by distance. Use this for point lights.
- **Linear** is flat and fake. Fine for a UI glow, not for world lights.
- **Spot** = smoothstep between an outer and an inner cone angle, times the distance falloff. A hard cone edge looks like a stage prop; the smoothstep is what makes a torch beam look soft.

Practical limits on a phone: budget lights per scene (a few dynamic, the rest baked or faked with textures), keep shadow resolution low, and test on the oldest device you support.

## 11.4 Layered effects versus a flat dot

![Layered hit effect](../assets/gif/fx_layers.gif)

Left: one orange circle shrinking. Right: the same moment built from layers (hot core, expanding ring, sparks with gravity, smoke that appears late, a light pool on the ground), all added in linear HDR then tone mapped once. The layered one reads as an impact even at 180 pixels. Each layer has a different lifetime and a different ease, which is what removes the "one sprite playing" look. See [4.7](04-visuals-lighting-effects.md) for the full list of layers and the tier rules for reducing them on slow devices.

## 11.5 Try this

1. In `render.py`, set the gold roughness to 0.6 and watch it turn to brushed metal.
2. Replace `aces` by a hard clip in `materials()` and compare the highlights.
3. Change the light direction `L` and note where toon bands and wrap lighting break first.

Back: [10. Lessons log](10-lessons.md). Next: [12. Cookbook: gameplay feel](12-cookbook-gameplay-feel.md)
