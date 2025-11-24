//+------------------------------------------------------------------+
//| EMA_Intrabar_PinePort.mq5                                        |
//| Port of PineScript "Single EMA Trend Align" into MQL5 EA         |
//| - EMA intrabar crossing using current bar open/close (every tick)|
//| - qtyUser units map to lots via InpUnitsPerLot (default 5 -> 0.1) |
//| - per-trade risk = InpMaxLossPct of equity split across units    |
//| - StopLoss = entry +/- per_unit_price_risk (price units)         |
//+------------------------------------------------------------------+
#property copyright "Port for user"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

input int      Inp_EMA_Length    = 8;         // EMA length (change to 13 if you want)
input ENUM_TIMEFRAMES InpTF     = PERIOD_M1; // timeframe (M1 recommended)
input int      qtyUser           = 5;         // Order quantity in units (like Pine qty)
input double   InpUnitsPerLot    = 50.0;      // Units per 1 lot -> qtyUser/InpUnitsPerLot = lots (5/50 = 0.1 lot)
input double   InpMaxLossPct     = 0.02;      // Max loss per trade fraction of equity (2%)
input int      InpCooldownSec    = 0;         // optional cooldown between trades (seconds), 0=disabled
input bool     InpDebug          = true;      // verbose logs

CTrade trade;

// EMA handle
int ma_handle = INVALID_HANDLE;

//--------------------------------------------------------------------
int OnInit()
  {
   if(Inp_EMA_Length <= 0) { Print("Invalid EMA length"); return(INIT_FAILED); }
   if(qtyUser <= 0) { Print("Invalid qtyUser"); return(INIT_FAILED); }
   if(InpUnitsPerLot <= 0.0) { Print("Invalid InpUnitsPerLot"); return(INIT_FAILED); }
   if(InpMaxLossPct <= 0.0 || InpMaxLossPct >= 1.0) { Print("Invalid InpMaxLossPct"); return(INIT_FAILED); }

   trade.SetExpertMagicNumber((ulong)20250819);

   // create EMA handle; buffer 0 contains EMA values (current bar included)
   ma_handle = iMA(_Symbol, InpTF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   if(ma_handle == INVALID_HANDLE)
     {
      Print("Failed to create EMA handle.");
      // still allow EA to run, but it will skip until handle valid
     }

   if(InpDebug)
     {
      PrintFormat("EA init: EMA=%d TF=%d qtyUnits=%d UnitsPerLot=%.1f => default lots=%.4f MaxLoss%%=%.2f",
                  Inp_EMA_Length, (int)InpTF, qtyUser, InpUnitsPerLot, ((double)qtyUser / InpUnitsPerLot), InpMaxLossPct*100.0);
      PrintFormat("Symbol metrics: POINT=%.8g TICK_VALUE=%.8g TICK_SIZE=%.8g CONTRACT_SIZE=%.8g STOP_LEVEL=%d",
                  SymbolInfoDouble(_Symbol, SYMBOL_POINT),
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE),
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE),
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE),
                  (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL));
     }

   return(INIT_SUCCEEDED);
  }

//--------------------------------------------------------------------
void OnDeinit(const int reason)
  {
   if(ma_handle != INVALID_HANDLE)
     {
      IndicatorRelease(ma_handle);
      ma_handle = INVALID_HANDLE;
     }
  }

//--------------------------------------------------------------------
// Helper: robust position check (works in hedge/netting)
bool HasPositionType(int pos_type)
  {
   // quick path
   if(PositionSelect(_Symbol))
     {
      long ptype = PositionGetInteger(POSITION_TYPE);
      if((int)ptype == pos_type) return(true);
     }
   // iterate positions
   for(int i=0;i<PositionsTotal();i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(sym != _Symbol) continue;
      long ptype2 = PositionGetInteger(POSITION_TYPE);
      if((int)ptype2 == pos_type) return(true);
     }
   return(false);
  }

//--------------------------------------------------------------------
// Get current EMA value (current bar EMA, updated each tick)
bool GetCurrentEMA(double &ema_out)
  {
   ema_out = EMPTY_VALUE;
   if(ma_handle == INVALID_HANDLE) return(false);
   double buf[];
   if(CopyBuffer(ma_handle, 0, 0, 1, buf) == 1)
     {
      ema_out = buf[0];
      return(true);
     }
   return(false);
  }

//--------------------------------------------------------------------
// OnTick: intrabar checks (current bar open & close similar to Pine script)
void OnTick()
  {
   static datetime lastTradeTime = 0;

   // cooldown
   if(InpCooldownSec > 0 && TimeCurrent() - lastTradeTime < InpCooldownSec) return;

   // read current candle open and close (intrabar, updated each tick)
   double currOpen  = iOpen(_Symbol, InpTF, 0);
   double currClose = iClose(_Symbol, InpTF, 0); // last tick price on current bar

   double currEMA;
   if(!GetCurrentEMA(currEMA))
     {
      if(InpDebug) Print("EMA not available -> skipping tick");
      return;
     }

   // Pine logic: longSignal = close > ema and open < ema
   bool longSignal  = (currOpen < currEMA) && (currClose > currEMA);
   bool shortSignal = (currOpen > currEMA) && (currClose < currEMA);

   if(InpDebug && (longSignal || shortSignal))
      PrintFormat("Signal tick: time=%s open=%.8g close=%.8g EMA=%.8g long=%d short=%d",
                  TimeToString(TimeCurrent(), TIME_SECONDS), currOpen, currClose, currEMA, (int)longSignal, (int)shortSignal);

   // guard: no signal -> nothing to do
   if(!longSignal && !shortSignal) return;

   // requested lots mapping: qtyUser units -> lots
   double requested_lots = ((double)qtyUser) / InpUnitsPerLot;
   // respect broker volume step/min/max
   double vol_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vol_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vol_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(vol_min <= 0.0 || vol_step <= 0.0) { if(InpDebug) Print("Invalid symbol volume info"); return; }

   double steps = MathRound(requested_lots / vol_step);
   double final_volume = steps * vol_step;
   if(final_volume < vol_min) final_volume = vol_min;
   if(vol_max > 0.0 && final_volume > vol_max) final_volume = vol_max;

   // compute per-unit price risk (Pine assumption: 1 unit P&L = price difference * 1)
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0) { if(InpDebug) Print("Invalid equity"); return; }
   double max_loss_value = equity * InpMaxLossPct;

   // avoid division by zero
   int safe_qty = qtyUser > 0 ? qtyUser : 1;
   double per_unit_price_risk = max_loss_value / (double)safe_qty; // price units

   // minimum stop in price units (avoid zero tiny stops)
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0) { if(InpDebug) Print("Invalid POINT"); return; }
   double min_stop_price = point * 5.0;
   if(per_unit_price_risk < min_stop_price) per_unit_price_risk = min_stop_price;

   // ensure stop is >= broker min stop (SYMBOL_TRADE_STOPS_LEVEL * point)
   long stop_level_pts = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double broker_min_stop = stop_level_pts * point;
   if(per_unit_price_risk < broker_min_stop)
     {
      // try to reduce lots to satisfy broker min stop when possible
      // compute max lots allowed if we must use broker_min_stop
      double contract_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
      // Use MaxLotsForMinStop-like computation (simple fallback)
      double max_lots_allowed = -1;
      double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tick_value > 0.0 && tick_size > 0.0 && broker_min_stop > 0.0)
        {
         double ticks_min = broker_min_stop / tick_size;
         double loss_per_lot = tick_value * ticks_min;
         if(loss_per_lot > 0.0) max_lots_allowed = max_loss_value / loss_per_lot;
        }
      else if(contract_size > 0.0 && broker_min_stop > 0.0)
        {
         double loss_per_lot = contract_size * broker_min_stop;
         if(loss_per_lot > 0.0) max_lots_allowed = max_loss_value / loss_per_lot;
        }

      if(InpDebug) PrintFormat("per_unit_price_risk %.8g < broker_min_stop %.8g -> max_lots_allowed=%.6f", per_unit_price_risk, broker_min_stop, max_lots_allowed);

      if(max_lots_allowed <= 0.0)
        {
         if(InpDebug) Print("Cannot respect 2% cap with broker min stop -> skipping trade");
         return;
        }

      // reduce volume to fit max_lots_allowed
      double max_steps = MathFloor(max_lots_allowed / vol_step);
      double reduced_volume = max_steps * vol_step;
      if(reduced_volume < vol_min)
        {
         if(InpDebug) Print("Reduced volume < min -> skipping trade");
         return;
        }
      if(reduced_volume < final_volume)
        {
         if(InpDebug) PrintFormat("Reducing lots from %.6f to %.6f to respect broker min stop", final_volume, reduced_volume);
         final_volume = reduced_volume;
        }

      // and use broker_min_stop as per_unit_price_risk now (safe fallback)
      per_unit_price_risk = broker_min_stop;
     }

   if(per_unit_price_risk <= 0.0) { if(InpDebug) Print("Invalid computed stop -> skipping"); return; }

   // price levels for SL based on side (Pine uses entryPrice +/- per_unit_price_risk)
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) { if(InpDebug) Print("Invalid market prices"); return; }

   // Decide final action, mirror Pine ordering: close opposite, then entry
   if(longSignal)
     {
      // skip if already long
      if(HasPositionType(POSITION_TYPE_BUY)) { if(InpDebug) Print("Already long -> skip"); return; }
      // close short(s)
      if(HasPositionType(POSITION_TYPE_SELL))
        {
         if(InpDebug) Print("Closing existing short before entering long");
         trade.PositionClose(_Symbol); // best-effort
        }
      double sl_price = NormalizeDouble(ask - per_unit_price_risk, (int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS));
      // place market buy with SL
      bool ok = trade.Buy(final_volume, NULL, 0.0, sl_price, 0.0, "PinePort Long");
      if(ok)
        {
         lastTradeTime = TimeCurrent();
         if(InpDebug) PrintFormat("BUY placed lot=%.6f SL=%.8g units=%d per_unit_risk=%.8g", final_volume, sl_price, qtyUser, per_unit_price_risk);
        }
      else
        {
         if(InpDebug) PrintFormat("BUY failed Err=%d Retcode=%d", GetLastError(), trade.ResultRetcode());
        }
     }
   else if(shortSignal)
     {
      if(HasPositionType(POSITION_TYPE_SELL)) { if(InpDebug) Print("Already short -> skip"); return; }
      if(HasPositionType(POSITION_TYPE_BUY))
        {
         if(InpDebug) Print("Closing existing long before entering short");
         trade.PositionClose(_Symbol);
        }
      double sl_price = NormalizeDouble(bid + per_unit_price_risk, (int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS));
      bool ok = trade.Sell(final_volume, NULL, 0.0, sl_price, 0.0, "PinePort Short");
      if(ok)
        {
         lastTradeTime = TimeCurrent();
         if(InpDebug) PrintFormat("SELL placed lot=%.6f SL=%.8g units=%d per_unit_risk=%.8g", final_volume, sl_price, qtyUser, per_unit_price_risk);
        }
      else
        {
         if(InpDebug) PrintFormat("SELL failed Err=%d Retcode=%d", GetLastError(), trade.ResultRetcode());
        }
     }
  }
//+------------------------------------------------------------------+
