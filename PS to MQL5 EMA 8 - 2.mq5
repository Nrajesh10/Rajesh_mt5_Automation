//+------------------------------------------------------------------+
//| EMA_PinePort_Intrabar.mq5                                        |
//| Port of the PineScript "Single EMA Trend Align" into MQL5        |
//| - Intrabar crossing: (open < EMA && close > EMA) => Long         |
//| - Units-based sizing: qtyUser / InpUnitsPerLot -> lots           |
//| - Per-trade risk = InpMaxLossPct * equity / qtyUser (price units)|
//+------------------------------------------------------------------+
#property copyright "Generated for user"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

input int      Inp_EMA_Length   = 8;            // EMA length (from Pine default)
input ENUM_TIMEFRAMES InpTF    = PERIOD_M5;    // Timeframe (Pine title says 5 min)
input int      qtyUser          = 5;            // units (Pine qty)
input double   InpUnitsPerLot   = 50.0;         // units per 1 lot -> qtyUser/InpUnitsPerLot = lots (5/50 = 0.1)
input double   InpMaxLossPct    = 0.02;         // max loss per trade fraction of equity (2%)
input int      InpCooldownSec   = 0;            // optional cooldown between trades (seconds)
input bool     InpDebug         = true;         // verbose logs

CTrade trade;

// indicator handle for EMA
int ma_handle = INVALID_HANDLE;

//--------------------------------------------------------------------
// StopDistanceForLots: compute allowed stop distance (price units)
// so that loss for `lots` <= max_loss_value
//--------------------------------------------------------------------
double StopDistanceForLots(double lots, double max_loss_value)
  {
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tick_value > 0.0 && tick_size > 0.0)
     {
      double denom = tick_value * lots;
      if(denom <= 0.0) return(-1);
      double ticks_allowed = max_loss_value / denom;
      if(ticks_allowed <= 0.0) return(-1);
      double distance_price = ticks_allowed * tick_size;
      return(distance_price);
     }

   double contract_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   if(contract_size > 0.0)
     {
      double value_per_price_unit = contract_size * lots;
      if(value_per_price_unit <= 0.0) return(-1);
      double distance_price = max_loss_value / value_per_price_unit;
      if(distance_price <= 0.0) return(-1);
      return(distance_price);
     }

   return(-1);
  }

//--------------------------------------------------------------------
// MaxLotsForMinStop: compute maximum lots allowed so loss at min_stop <= max_loss_value
//--------------------------------------------------------------------
double MaxLotsForMinStop(double max_loss_value, double min_stop_price)
  {
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tick_value > 0.0 && tick_size > 0.0 && min_stop_price > 0.0)
     {
      double ticks_min = min_stop_price / tick_size;
      if(ticks_min <= 0.0) return(-1);
      double loss_per_lot = tick_value * ticks_min;
      if(loss_per_lot <= 0.0) return(-1);
      double max_lots = max_loss_value / loss_per_lot;
      return(max_lots);
     }

   double contract_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   if(contract_size > 0.0 && min_stop_price > 0.0)
     {
      double loss_per_lot = contract_size * min_stop_price;
      if(loss_per_lot <= 0.0) return(-1);
      double max_lots = max_loss_value / loss_per_lot;
      return(max_lots);
     }

   return(-1);
  }

//--------------------------------------------------------------------
int OnInit()
  {
   if(Inp_EMA_Length <= 0) { Print("Invalid EMA length"); return(INIT_FAILED); }
   if(qtyUser <= 0) { Print("Invalid qtyUser"); return(INIT_FAILED); }
   if(InpUnitsPerLot <= 0.0) { Print("Invalid InpUnitsPerLot"); return(INIT_FAILED); }
   if(InpMaxLossPct <= 0.0 || InpMaxLossPct >= 1.0) { Print("Invalid InpMaxLossPct"); return(INIT_FAILED); }

   trade.SetExpertMagicNumber((ulong)20250819);

   // create EMA handle (buffer 0)
   ma_handle = iMA(_Symbol, InpTF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   if(ma_handle == INVALID_HANDLE)
     {
      Print("Failed to create EMA handle.");
      // EA will skip until handle valid
     }

   if(InpDebug)
     {
      PrintFormat("Init: EMA=%d TF=%d qtyUser=%d UnitsPerLot=%.1f -> lots=%.4f MaxLoss%%=%.2f",
                  Inp_EMA_Length, (int)InpTF, qtyUser, InpUnitsPerLot, ((double)qtyUser/InpUnitsPerLot), InpMaxLossPct*100.0);
      PrintFormat("Symbol: POINT=%.8g TICK_VALUE=%.8g TICK_SIZE=%.8g CONTRACT_SIZE=%.8g STOP_LEVEL=%d",
                  SymbolInfoDouble(_Symbol,SYMBOL_POINT),
                  SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE),
                  SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE),
                  SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE),
                  (int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL));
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
// Helper: robust position check (works for hedge/netting)
bool HasPositionType(int pos_type)
  {
   // quick path: PositionSelect may work
   if(PositionSelect(_Symbol))
     {
      long ptype = PositionGetInteger(POSITION_TYPE);
      if((int)ptype == pos_type) return(true);
     }
   // iterate positions for hedge brokers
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
// Read EMA current value (index 0)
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
void OnTick()
  {
   static datetime lastTradeTime = 0;

   // cooldown
   if(InpCooldownSec > 0 && TimeCurrent() - lastTradeTime < InpCooldownSec) return;

   // get intrabar current open and close for the selected TF
   double currOpen = iOpen(_Symbol, InpTF, 0);
   double currClose = iClose(_Symbol, InpTF, 0); // last tick price on current TF bar

   double currEMA;
   if(!GetCurrentEMA(currEMA))
     {
      if(InpDebug) Print("EMA not ready -> skip tick");
      return;
     }

   // Pine intrabar logic
   bool longSignal  = (currOpen < currEMA) && (currClose > currEMA);
   bool shortSignal = (currOpen > currEMA) && (currClose < currEMA);

   if(InpDebug && (longSignal || shortSignal))
      PrintFormat("Signal: long=%d short=%d time=%s open=%.8g close=%.8g EMA=%.8g",
                  (int)longSignal, (int)shortSignal, TimeToString(TimeCurrent(), TIME_SECONDS), currOpen, currClose, currEMA);

   if(!longSignal && !shortSignal) return;

   // compute requested lots from units mapping
   double requested_lots = ((double)qtyUser) / InpUnitsPerLot;

   // symbol volume params
   double vol_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vol_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vol_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(vol_min <= 0.0 || vol_step <= 0.0) { if(InpDebug) Print("Invalid volume info"); return; }

   double steps = MathRound(requested_lots / vol_step);
   double final_volume = steps * vol_step;
   if(final_volume < vol_min) final_volume = vol_min;
   if(vol_max > 0.0 && final_volume > vol_max) final_volume = vol_max;

   // equity & per-unit price risk (Pine assumption)
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0) { if(InpDebug) Print("Invalid equity"); return; }
   double max_loss_value = equity * InpMaxLossPct;

   int safe_qty = qtyUser > 0 ? qtyUser : 1;
   double per_unit_price_risk = max_loss_value / (double)safe_qty; // price units per unit

   // minimum stop distance (price units)
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0) { if(InpDebug) Print("Invalid POINT"); return; }
   double min_stop_price = point * 5.0;
   if(per_unit_price_risk < min_stop_price) per_unit_price_risk = min_stop_price;

   // ensure stop >= broker min stop (SYMBOL_TRADE_STOPS_LEVEL * point)
   long stop_level_pts = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double broker_min_stop = stop_level_pts * point;
   if(per_unit_price_risk < broker_min_stop)
     {
      // compute max lots allowed for broker_min_stop
      double max_lots_allowed = MaxLotsForMinStop(max_loss_value, broker_min_stop);
      if(InpDebug) PrintFormat("per_unit_price_risk %.8g < broker_min_stop %.8g -> max_lots_allowed=%.6f", per_unit_price_risk, broker_min_stop, max_lots_allowed);

      if(max_lots_allowed <= 0.0)
        {
         if(InpDebug) Print("Cannot respect 2% cap with broker min stop -> skipping trade");
         return;
        }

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

      // use broker min stop as final per_unit_price_risk
      per_unit_price_risk = broker_min_stop;
     }

   if(per_unit_price_risk <= 0.0) { if(InpDebug) Print("Invalid per_unit_price_risk -> skip"); return; }

   // market prices
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) { if(InpDebug) Print("Invalid market prices"); return; }

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   // final actions: close opposite then enter
   if(longSignal)
     {
      if(HasPositionType(POSITION_TYPE_BUY)) { if(InpDebug) Print("Already long -> skip"); return; }
      if(HasPositionType(POSITION_TYPE_SELL))
        {
         if(InpDebug) Print("Closing existing short before long");
         trade.PositionClose(_Symbol);
        }

      double sl_price = NormalizeDouble(ask - per_unit_price_risk, digits);
      bool ok = trade.Buy(final_volume, NULL, 0.0, sl_price, 0.0, "PineLong");
      if(ok)
        {
         lastTradeTime = TimeCurrent();
         if(InpDebug) PrintFormat("BUY placed lot=%.6f SL=%.8g per_unit_risk=%.8g units=%d", final_volume, sl_price, per_unit_price_risk, qtyUser);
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
         if(InpDebug) Print("Closing existing long before short");
         trade.PositionClose(_Symbol);
        }

      double sl_price = NormalizeDouble(bid + per_unit_price_risk, digits);
      bool ok = trade.Sell(final_volume, NULL, 0.0, sl_price, 0.0, "PineShort");
      if(ok)
        {
         lastTradeTime = TimeCurrent();
         if(InpDebug) PrintFormat("SELL placed lot=%.6f SL=%.8g per_unit_risk=%.8g units=%d", final_volume, sl_price, per_unit_price_risk, qtyUser);
        }
      else
        {
         if(InpDebug) PrintFormat("SELL failed Err=%d Retcode=%d", GetLastError(), trade.ResultRetcode());
        }
     }
  }
//+------------------------------------------------------------------+
