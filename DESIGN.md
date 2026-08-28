# Design spec

Extracted by sampling the reference mockup pixel by pixel rather than eyeballing it, so the
build has real targets. Mockup is 2000x2000; the slab measures 187 x 900 px in that space.

## The slab

The pill is **not a floating rounded rectangle**. It is a black slab flush to the right screen
edge, shaped so it reads as moulded into the bezel.

Its leading profile is an **S-curve** at both ends:

```
screen edge ─┐                     the boundary leaves the screen edge,
             │  concave            bows CONCAVE (wallpaper pushes right),
             ╰─╮                   inflects, then bows CONVEX (slab pushes
               ╰──╮  convex        left) and settles tangent to the straight
                  ╰──────          leading edge
                  │
                  │  straight leading edge
```

This is the MacBook notch "ear" profile rotated onto the right edge, and it is the entire
reason the thing looks like hardware rather than a window. A plain rounded rectangle — what
v1 shipped — reads as a floating widget no matter how it is coloured.

Measured in mockup pixels:

| | px | notes |
|---|---|---|
| slab width | 187 | |
| slab height | 900 | 3 providers |
| S-curve horizontal run | ~185 | ≈ full slab width |
| S-curve vertical run | ~120 | |

The horizontal run exceeds the vertical run, so the S is **not** two quarter-circles of equal
radius. It must be built from cubic Béziers with independently controllable extents, or it
will look wrong. Trailing edge has no radius at all: it bleeds off screen.

## Rings

Concentric, and the order matters:

1. Grey **track**: a full circle, stroke ~14px.
2. Coloured **arc** on top of the track, same stroke, **round caps**, starting at 12 o'clock,
   sweeping clockwise.
3. A darker **face** circle inset inside the track.
4. The provider **mark** in white, centred on the face.

The percentage sits **below** the ring in white, roughly 40px cap height in mockup space.

| | px (mockup) | proposed pt |
|---|---|---|
| ring outer diameter | ~110 | 34 |
| ring stroke | ~14 | 4 |
| face circle diameter | ~85 | 26 |
| mark | ~45 | 14 |
| percent text | ~40 | 13, semibold |
| gap between groups | ~90 | 22 |
| slab width | 187 | 58 |

Scale factor ≈ 3.2 mockup px per point.

## Colours (sampled, not guessed)

| element | hex |
|---|---|
| Claude arc | `#FF3C00` |
| OpenAI arc | `#00FF89` |
| Gemini arc | `#F0FF00` |
| slab | `#000000` |
| ring track | `#3A3A3A` |
| ring face | `#1C1C1C` |
| text | `#FFFFFF` |

Note these are saturated, near-neon values. The v1 palette used muted brand-ish tones and read
as dull against them. The arcs are meant to glow.

## Popover

A black rounded rectangle with a **speech-bubble tail** pointing right, at the vertical centre
of the ring it belongs to. Corner radius ~40px (12pt). Contents:

```
✳  Claude Usage
Current session                    Resets in 51 min
▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░
73% Used
All models                      Resets Thu 12:00 AM
▓▓░░░░░░░░░░░░░░░░░░░░░░░░
7% Used
```

Row order is label + right-aligned reset time, then the bar, then the percentage **beneath**
the bar. Bars are full-width capsules with a dark track.

## What v1 got wrong

- Floating rounded rect instead of an edge-moulded slab.
- Rings had the mark and the arc at the same radius; the reference separates them into a
  ring around a distinct face circle.
- Percentages were 10pt secondary grey; they should be 13pt white and prominent.
- Colours were muted brand approximations instead of the saturated arcs.
- No tail on the popover, so it floated free of the ring it described.
