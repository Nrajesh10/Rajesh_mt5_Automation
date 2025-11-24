//+------------------------------------------------------------------+
//| EMA13_Scalper_M1_0.1lot.mq5                                      |
//| EMA-only scalper (default EMA=13 on M1), default lot = 0.1       |
//| Safety: enforces max loss per trade <= InpMaxLossPct (2% default)|
//| Respects broker min/step/max volume and min stop-levels.         |
//+------------------------------------------------------------------+
#property copyright "Generated for user"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

input int      Inp_EMA_Length   = 13;            // EMA length (13 recommended)
input ENUM_TIMEFRAMES InpTF    = PERIOD_M1;     // Timeframe to evaluate (M1)
input double   InpLot          = 0.1;           // Fixed lot (default 0.1 as requested)
input double   InpMaxLossPct   = 0.02;          // Max loss per trade as fraction of equity (<= 1.0)
input double   InpTPFactor     = 1.0;           // TP = TPFactor * computed SL distance
input int      InpCooldownSec  = 30;            // Min seconds between trades (cooldown)
input bool     InpDebug        = true;          // verbose logs

CTrade trade;

// indicator handle
int ma_handle = INVALID_HANDLE;

//--------------------------------------------------------------------
// Compute allowed stop distance (price units) so that loss for `lots` <= max_loss_value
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

   // fallback to contract_size (value per 1 price unit)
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
// Compute maximum lots allowed so that using min_stop_price results <= max_loss_value
//--------------------------------------------------------------------
double MaxLotsForMinStop(double max_loss_value, double min_stop_price)
  {
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TRADE_TICK_VALUE); // safe try, but we'll also use SYMBOL_TRADE_TICK_VALUE below
   // NOTE: some brokers may not populate tick_value; main logic uses SYMBOL_TRADE_TICK_VALUE below

   double tick_value2 = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size   = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tick_value2 > 0.0 && tick_size > 0.0 && min_stop_price > 0.0)
     {
      double ticks_min = min_stop_price / tick_size;
      if(ticks_min <= 0.0) return(-1);
      double loss_per_lot = tick_value2 * ticks_min;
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
   if(InpLot <= 0.0) { Print("Invalid InpLot"); return(INIT_FAILED); }
   if(InpMaxLossPct <= 0.0 || InpMaxLossPct >= 1.0) { Print("Invalid InpMaxLossPct"); return(INIT_FAILED); }

   trade.SetExpertMagicNumber((ulong)11223344);

   // create EMA handle (buffer 0)
   ma_handle = iMA(_Symbol, InpTF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   if(ma_handle == INVALID_HANDLE)
     {
      Print("Failed to create EMA handle.");
      // allow EA to run but it will skip until handle valid
     }

   if(InpDebug)
     {
      PrintFormat("EMA13_Scalper Init: EMA=%d TF=%d Lot=%.2f MaxLoss%%=%.2f TPfactor=%.2f Cooldown=%ds",
                  Inp_EMA_Length, (int)InpTF, InpLot, InpMaxLossPct*100.0, InpTPFactor, InpCooldownSec);
      PrintFormat("Symbol metrics: TICK_VALUE=%.8g TICK_SIZE=%.8g CONTRACT_SIZE=%.8g POINT=%.8g STOP_LEVEL=%d",
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE),
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE),
                  SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE),
                  SymbolInfoDouble(_Symbol, SYMBOL_POINT),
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
// helper: returns whether any position of given type exists for symbol (robust for hedge/netting)
//--------------------------------------------------------------------
bool HasPositionType(int pos_type)
  {
   // quick check: PositionSelect may work for netting brokers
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
void OnTick()
  {
   static datetime lastProcessedBar = 0;
   static datetime lastTradeTime = 0;

   // operate once per closed bar of selected timeframe
   datetime prevBarTime = (datetime)iTime(_Symbol, InpTF, 1);
   if(prevBarTime == lastProcessedBar) return;
   lastProcessedBar = prevBarTime;

   // cooldown between trades
   if(TimeCurrent() - lastTradeTime < InpCooldownSec) return;

   // read previous bar OHLC
   double prevOpen  = iOpen(_Symbol, InpTF, 1);
   double prevClose = iClose(_Symbol, InpTF, 1);

   // read EMA previous closed bar via handle+CopyBuffer
   double prevEMA = EMPTY_VALUE;
   if(ma_handle != INVALID_HANDLE)
     {
      double ma_buf[];
      if(CopyBuffer(ma_handle, 0, 1, 1, ma_buf) == 1)
         prevEMA = ma_buf[0];
      else
        {
         if(InpDebug) Print("CopyBuffer failed for EMA; skipping this bar.");
         return;
        }
     }
   else
     {
      if(InpDebug) Print("ma_handle invalid; skipping.");
      return;
     }

   if(prevEMA == EMPTY_VALUE) { if(InpDebug) Print("EMA value empty; skipping."); return; }

   bool longSignal  = (prevOpen < prevEMA) && (prevClose > prevEMA); // cross up
   bool shortSignal = (prevOpen > prevEMA) && (prevClose < prevEMA); // cross down

   if(!longSignal && !shortSignal) return;

   // --- Sizing & stop calculation ---
   double volume_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double volume_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double volume_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(volume_min <= 0.0 || volume_step <= 0.0) { if(InpDebug) Print("Invalid symbol volume info"); return; }

   // requested lot from input (adjust to step)
   double requested_lots = InpLot;
   double steps = MathRound(requested_lots / volume_step);
   double final_volume = steps * volume_step;
   if(final_volume < volume_min) final_volume = volume_min;
   if(volume_max > 0.0 && final_volume > volume_max) final_volume = volume_max;

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0) { if(InpDebug) Print("Invalid equity"); return; }
   double max_loss_value = equity * InpMaxLossPct;

   double stop_distance = StopDistanceForLots(final_volume, max_loss_value);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0) { if(InpDebug) Print("Invalid point"); return; }
   long stop_level_points = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_stop_price = stop_level_points * point;

   if(InpDebug)
      PrintFormat("Sizing: req=%.4f final=%.4f stop_req=%.8g min_stop=%.8g equity=%.2f",
                  requested_lots, final_volume, stop_distance, min_stop_price, equity);

   // if stop distance too small or invalid, try reduce lots to satisfy min_stop
   if(stop_distance <= 0.0 || stop_distance < min_stop_price)
     {
      double max_lots_allowed = MaxLotsForMinStop(max_loss_value, min_stop_price);
      if(InpDebug) PrintFormat("Max lots allowed for min_stop=%.6f", max_lots_allowed);

      if(max_lots_allowed <= 0.0)
        {
         if(InpDebug) Print("Cannot respect max-loss with broker min-stop -> skipping trade.");
         return;
        }

      // reduce to nearest step not exceeding max_lots_allowed
      double max_steps = MathFloor(max_lots_allowed / volume_step);
      double reduced_volume = max_steps * volume_step;
      if(reduced_volume < volume_min)
        {
         if(InpDebug) Print("Reduced volume < min -> skipping.");
         return;
        }
      if(reduced_volume < final_volume)
        {
         if(InpDebug) PrintFormat("Reducing lots from %.4f to %.4f to respect cap.", final_volume, reduced_volume);
         final_volume = reduced_volume;
        }
      stop_distance = min_stop_price; // use broker min stop as final safe stop
     }

   if(stop_distance <= 0.0) { if(InpDebug) Print("Final stop invalid -> skip"); return; }

   // compute SL/TP absolute prices
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) { if(InpDebug) Print("Invalid market prices"); return; }

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   // perform trade
   if(longSignal)
     {
      // skip if already long
      if(HasPositionType(POSITION_TYPE_BUY)) { if(InpDebug) Print("Already long -> skip"); return; }

      double sl = NormalizeDouble(ask - stop_distance, digits);
      double tp = NormalizeDouble(ask + stop_distance * InpTPFactor, digits);

      bool ok = trade.Buy(final_volume, NULL, 0.0, sl, tp, "EMA13_Scalper BUY");
      if(ok)
        {
         if(InpDebug) PrintFormat("BUY placed lot=%.2f SL=%.8g TP=%.8g stop_dist=%.8g", final_volume, sl, tp, stop_distance);
         lastTradeTime = TimeCurrent();
        }
      else
        {
         if(InpDebug) PrintFormat("BUY failed Err=%d Retcode=%d", GetLastError(), trade.ResultRetcode());
        }
     }
   else if(shortSignal)
     {
      if(HasPositionType(POSITION_TYPE_SELL)) { if(InpDebug) Print("Already short -> skip"); return; }

      double sl = NormalizeDouble(bid + stop_distance, digits);
      double tp = NormalizeDouble(bid - stop_distance * InpTPFactor, digits);

      bool ok = trade.Sell(final_volume, NULL, 0.0, sl, tp, "EMA13_Scalper SELL");
      if(ok)
        {
         if(InpDebug) PrintFormat("SELL placed lot=%.2f SL=%.8g TP=%.8g stop_dist=%.8g", final_volume, sl, tp, stop_distance);
         lastTradeTime = TimeCurrent();
        }
      else
        {
         if(InpDebug) PrintFormat("SELL failed Err=%d Retcode=%d", GetLastError(), trade.ResultRetcode());
        }
     }
  }
//+------------------------------------------------------------------+
