#ifndef GUARD_EARTHBROWN_TRADE_EVOLUTION_H
#define GUARD_EARTHBROWN_TRADE_EVOLUTION_H

#include "constants/earthbrown.h"

// Script specials. See src/earthbrown_trade_evolution.c.
u16 EarthBrown_GetTradeStatus(void);
u16 EarthBrown_CheckTradeLead(void);
void EarthBrown_GiveTradePokemon(void);
u16 EarthBrown_CheckTradeReplacement(void);
void EarthBrown_ReturnTradePokemon(void);
u16 EarthBrown_CheckTradeEvolution(void);
void EarthBrown_StartTradeEvolution(void);
u16 EarthBrown_IsTradeGirlAway(void);
void EarthBrown_TradeGirlRunsOut(void);
void EarthBrown_StartTradeCooldown(void);
u16 EarthBrown_GiveShameNote(void);
u16 EarthBrown_IsApologyDue(void);
void EarthBrown_ApologizeToNina(void);

// Game hooks.
void EarthBrown_CountTradeCooldownStep(void);
void EarthBrown_UpdateTradeSaveOnContinue(void);
const u8 *EarthBrown_GetShameNoteDescription(void);

#endif // GUARD_EARTHBROWN_TRADE_EVOLUTION_H
