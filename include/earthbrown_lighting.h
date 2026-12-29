#ifndef GUARD_EARTHBROWN_LIGHTING_H
#define GUARD_EARTHBROWN_LIGHTING_H

// Time-of-day lighting on the field. EarthBrown builds only.
// See src/earthbrown_lighting.c.

void EarthBrownLighting_Update(void);            // once per main loop
const u16 *EarthBrownLighting_GetPalette(void);  // what to send to palette RAM
const u16 *EarthBrownLighting_Recompose(void);   // the same, after changing gPlttBufferFaded
void EarthBrownLighting_OnHeapReset(void);

// Window glass, lit at night.
const u16 *EarthBrownLighting_GetMetatileTiles(const u16 *tiles, const struct MapLayout *layout, u16 *buffer);
void EarthBrownLighting_CopyWindowPalette(u16 *palettes);

#endif // GUARD_EARTHBROWN_LIGHTING_H
