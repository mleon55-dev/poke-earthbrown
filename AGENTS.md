# Pokémon EarthBrown development instructions

EarthBrown is a personal FireRed-based GBA project. Its planned Johto expansion and quality-of-life changes must preserve the retail interoperability described below.

Read [the compatibility requirements](docs/earthbrown-compatibility.md) and [the roadmap](docs/earthbrown-roadmap.md) before changing save data, cartridge identity, Pokémon data, link activities, battle rules, or persistent progression. Apply the relevant checks to other changes as well.

For multiplayer or migration changes, also review the [link protocol and Pal Park engineering notes](docs/earthbrown-compatibility.md#link-protocol-and-pal-park-engineering-notes) and the hardware test matrix.

## Cartridge and save constraints

- Keep the ROM within the GBA's 32 MiB address window and the target board's capacity. Measure linked content and the final image when building. The roadmap's 28 MiB content target is a planning budget.
- Preserve the retail 128 KiB banked Flash save format. Keep save block sizes, field offsets, sector IDs, checksums, signatures, counters, and rotating slots compatible with English FireRed 1.1. Preserve the Hall of Fame and Trainer Tower sectors.
- Keep boxed Pokémon records at 80 bytes, party records at 100 bytes, and the 14 boxes of 30. Compare compiled layouts and checksum coverage when modifying save structures.
- Allocate new persistent state from audited event flags, variables, or existing serialized reserves. Document assignments, size, initialization, and ownership. Do not use sector padding, backup slots, or special sectors for EarthBrown state. Ensure state survives a DS Pal Park write.
- Preserve the valid GBA header, English FireRed game code `BPRE`, and Game Freak ROM metadata at offset `0x100`, including correct sizes, offsets, and pointers. EarthBrown branding can appear on the title screen and in the ROM filename.

## GBA trading, battling, and other player interactions

- Preserve retail Generation III species, move, item, Ability, Ball, language, and origin values and Pokémon record encoding. Ensure Pokémon caught in Johto can be traded and migrated using valid retail data.
- Preserve link packet formats, version identification, progression gates, and supported modes. Check Game Link Cable compatibility with FireRed, LeafGreen, Ruby, Sapphire, and Emerald, and Wireless Adapter compatibility with FireRed, LeafGreen, and Emerald where supported.
- Keep link battle calculations, move effects, turn order, and RNG consumption consistent with retail behavior on both consoles. If a local bug fix or new mechanic changes outcomes, isolate the retail-compatible path for linked battles and add a regression scenario.
- Consider Union Room trades, battles, chat and Trainer Cards, plus shared minigames and supported Wonder Card or News sharing. Preserve each activity's retail partner restrictions and player counts.

## Nintendo DS Pal Park

- Preserve one-way migration to Diamond, Pearl, Platinum, HeartGold, and SoulSilver on a DS or DS Lite with a compatible Slot-2 cartridge. Keep normal eligibility checks and retail-compatible Pokémon records.
- Verify that the DS can identify, read, and write the cartridge. After migrating six eligible boxed Pokémon, reload EarthBrown and confirm only those Pokémon were removed. Check the save slots, party, remaining boxes, and EarthBrown quest, travel, and roamer state.
- A successful GBA boot and save does not establish DS compatibility. Use disposable saves for hardware tests and record the cartridge board, consoles, games, and results.

## Change review and verification

1. Identify whether the change affects ROM identity, save layout or state, exchanged Pokémon, link behavior, or Pal Park. Review the relevant compatibility requirements before implementation.
2. Add or update focused regression checks for affected behavior. Build when the toolchain is available and check ROM size and relevant structure sizes or offsets. Test saves across reloads and both rotating slots when persistence changes.
3. For link or migration changes, use the [hardware test matrix](docs/earthbrown-compatibility.md#hardware-test-matrix). Test both link directions and use stock games as controls. Run physical Pal Park tests before claiming hardware compatibility.
4. Report checks performed and any untested hardware or compatibility risks. Update the compatibility document and roadmap when allocations, assumptions, or test results change.
