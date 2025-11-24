//+------------------------------------------------------------------+
//|                                                    EMA_RiskEA.mq5 |
//|  Debuggable version: verbose logging + test-forced trades option |
//|  Fixed: use prevBarTime for ObjectCreate (no Time[0] usage)      |
//+------------------------------------------------------------------+
#property copyright "Generated for user"
#property version   "1.11"
#property strict

#include <Trade\Trade.mqh>

input int      Inp_EMA_Length   = 8;            // EMA length
input double   InpLots          = 1.0;          // Default lots (project rule: default quantity = 1)
input double   InpMaxLossPct    = 0.02;         // Max loss per trade as fraction of equity (2% default)
input ulong    InpMagicNumber   = 123456;       // EA magic number
input ENUM_TIMEFRAMES InpTF     = PERIOD_M5;    // Timeframe for signals (5min recommended)

input bool     InpDebugMode     = true;         // Print verbose debug logs (set true while testing)
input bool     InpForceTrade    = false;        // Force trades in tester (bypass risk skip). DANGEROUS for live!

CTrade trade;

//--------------------------------------------------------------------
// Helper: check if we have a buy/sell position on symbol
//--------------------------------------------------------------------
bool HasPosition(int pos_type)
  {
   if(PositionSelect(_Symbol))
     {
      long ptype = PositionGetInteger(POSITION_TYPE);
      return((int)ptype == pos_type);
     }
   return(false);
  }

//--------------------------------------------------------------------
// Helper: compute allowable stop distance (price units)
// Returns: stop_distance_in_price (positive number) or -1 if fail
//--------------------------------------------------------------------
double ComputeStopDistancePrice(double lots)
  {
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0)
     {
      if(InpDebugMode) Print("ComputeStopDistancePrice: invalid equity=", equity);
      return(-1);
     }

   double max_loss_value = equity * InpMaxLossPct;
   if(max_loss_value <= 0.0)
     {
      if(InpDebugMode) Print("ComputeStopDistancePrice: max_loss_value <= 0");
      return(-1);
     }

   // Preferred method: use tick value (money per tick per 1 lot) and tick size
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE); // money per tick per 1 lot
   double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);  // tick size in price units

   if(tick_value > 0.0 && tick_size > 0.0)
     {
      double denom = tick_value * lots;
      if(denom <= 0.0) return(-1);
      double ticks_allowed = max_loss_value / denom;
      if(ticks_allowed <= 0.0) return(-1);
      double distance_price = ticks_allowed * tick_size;
      return(distance_price);
     }

   // Fallback: try contract size & point (approximation)
   double contract_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(contract_size > 0.0 && point > 0.0)
     {
      double value_per_price_unit = contract_size * lots;
      if(value_per_price_unit <= 0.0) return(-1);
      double distance_price = max_loss_value / value_per_price_unit;
      if(distance_price <= 0.0) return(-1);
      return(distance_price);
     }

   // cannot compute
   return(-1);
  }

//--------------------------------------------------------------------
// Expert initialization
//--------------------------------------------------------------------
int OnInit()
  {
   if(InpLots <= 0.0)
     {
      Print("Invalid InpLots - must be > 0. EA disabled.");
      return(INIT_FAILED);
     }
   if(InpMaxLossPct <= 0.0 || InpMaxLossPct >= 1.0)
     {
      Print("Invalid InpMaxLossPct - must be between 0 and 1. EA disabled.");
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber((ulong)InpMagicNumber);
   PrintFormat("EMA_RiskEA initialized: EMA=%d TF=%d Lots=%.3f MaxLoss%%=%.2f Debug=%s ForceTrade=%s",
               Inp_EMA_Length, (int)InpTF, InpLots, InpMaxLossPct*100.0,
               InpDebugMode ? "ON":"OFF", InpForceTrade ? "ON":"OFF");
   return(INIT_SUCCEEDED);
  }

//--------------------------------------------------------------------
// Main tick - processes each closed bar once
//--------------------------------------------------------------------
void OnTick()
  {
   static datetime lastProcessed = 0;
   datetime prevBarTime = (datetime)iTime(_Symbol, InpTF, 1); // previous closed bar time
   if(prevBarTime == lastProcessed) return; // already processed this bar
   lastProcessed = prevBarTime;

   // READ previous bar OHLC
   double prevOpen  = iOpen(_Symbol, InpTF, 1);
   double prevHigh  = iHigh(_Symbol, InpTF, 1);
   double prevLow   = iLow(_Symbol, InpTF, 1);
   double prevClose = iClose(_Symbol, InpTF, 1);

   // GET EMA value for previous bar using handle + CopyBuffer
   int ma_handle = iMA(_Symbol, InpTF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   if(ma_handle == INVALID_HANDLE)
     {
      if(InpDebugMode) Print("iMA handle creation failed. Skipping this bar.");
      return;
     }

   double ma_buf[];
   if(CopyBuffer(ma_handle, 0, 1, 1, ma_buf) != 1)
     {
      if(InpDebugMode) Print("CopyBuffer failed for EMA handle. Releasing handle and skipping.");
      IndicatorRelease(ma_handle);
      return;
     }
   IndicatorRelease(ma_handle);

   double prevEMA = ma_buf[0];
   if(prevEMA == EMPTY_VALUE)
     {
      if(InpDebugMode) Print("EMA read returned EMPTY_VALUE. Skipping.");
      return;
     }

   // Determine signals (previous closed bar)
   bool longSignal  = (prevOpen  < prevEMA) && (prevClose > prevEMA);
   bool shortSignal = (prevOpen  > prevEMA) && (prevClose < prevEMA);

   // Debug: print bar + indicator info
   if(InpDebugMode)
     {
      PrintFormat("Bar %s | O=%.5g H=%.5g L=%.5g C=%.5g | EMA=%.5g | long=%d short=%d",
                  TimeToString(prevBarTime, TIME_DATE|TIME_MINUTES), prevOpen, prevHigh, prevLow, prevClose, prevEMA, (int)longSignal, (int)shortSignal);
     }

   if(!longSignal && !shortSignal)
     {
      if(InpDebugMode) Print("No signal on this bar.");
      return;
     }

   // Prepare volume respecting broker limits
   double volume_min  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double volume_step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double volume_max  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   if(volume_min <= 0.0 || volume_step <= 0.0)
     {
      if(InpDebugMode) Print("Symbol volume settings invalid. Skipping.");
      return;
     }

   // Normalize user requested lots to broker step (round to nearest)
   double requested = InpLots;
   double steps = MathRound(requested / volume_step);
   double final_volume = steps * volume_step;
   if(final_volume < volume_min) final_volume = volume_min;
   if(volume_max > 0.0 && final_volume > volume_max) final_volume = volume_max;

   // Compute stop distance (price units) for the final_volume to respect the equity-based max loss
   double stop_distance_price = ComputeStopDistancePrice(final_volume);

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0)
     {
      if(InpDebugMode) Print("Symbol point invalid. Skipping.");
      return;
     }

   // broker minimal stops level in points (distance from price)
   long stop_level_points = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_stop_price = stop_level_points * point;

   if(InpDebugMode)
     {
      PrintFormat("Volume requested=%.3f final=%.3f point=%.8g stop_level_points=%d min_stop_price=%.8g stop_distance_price=%.8g",
                  requested, final_volume, point, (int)stop_level_points, min_stop_price, stop_distance_price);
     }

   // If cannot compute stop_distance or it's too small, normally skip. But allow ForceTrade in testing.
   if(stop_distance_price <= 0.0)
     {
      if(InpForceTrade)
        {
         // set a conservative stop = max(min_stop_price, point * 10)
         stop_distance_price = MathMax(min_stop_price, point * 10.0);
         if(InpDebugMode) PrintFormat("ForceTrade ON: overriding stop_distance_price to %.8g", stop_distance_price);
        }
      else
        {
         if(InpDebugMode) Print("Unable to compute stop distance and ForceTrade OFF. Skipping trade.");
         return;
        }
     }

   if(stop_distance_price < min_stop_price)
     {
      if(InpForceTrade)
        {
         // bump to minimum allowed stop distance so order is accepted in tester
         if(InpDebugMode) PrintFormat("ForceTrade ON: required stop (%.8g) < broker min (%.8g). Using min_stop_price for SL.",
                                      stop_distance_price, min_stop_price);
         stop_distance_price = min_stop_price;
        }
      else
        {
         if(InpDebugMode) PrintFormat("Required stop (%.8g) < broker min stop (%.8g). Skipping trade to respect %.2f%% cap.",
                                      stop_distance_price, min_stop_price, InpMaxLossPct*100.0);
         return;
        }
     }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   // Now perform trade (LONG / SHORT)
   if(longSignal)
     {
      if(HasPosition(POSITION_TYPE_BUY))
        {
         if(InpDebugMode) Print("Already long - skipping new long entry.");
         return;
        }

      if(HasPosition(POSITION_TYPE_SELL))
        {
         if(InpDebugMode) Print("Closing existing short position before long entry.");
         if(!trade.PositionClose(_Symbol))
            if(InpDebugMode) Print("Failed to close short position. Error: ", GetLastError());
        }

      double sl_price = NormalizeDouble(ask - stop_distance_price, digits);
      double actual_distance = ask - sl_price;
      if(actual_distance < min_stop_price && !InpForceTrade)
        {
         if(InpDebugMode) PrintFormat("Computed SL distance %.8g < broker min %.8g. Skipping long.", actual_distance, min_stop_price);
         return;
        }

      trade.SetExpertMagicNumber((ulong)InpMagicNumber);
      bool ok = trade.Buy(final_volume, NULL, 0.0, sl_price, 0.0, "EMA Long");
      if(ok)
        {
         if(InpDebugMode) PrintFormat("Long opened: volume=%.3f SL=%.8g (maxLoss%%=%.2f)", final_volume, sl_price, InpMaxLossPct*100.0);
         // Visual mark (arrow) - only for testing: use prevBarTime (closed bar)
         if(InpDebugMode) ObjectCreate(0, "Long_"+IntegerToString((int)TimeCurrent()), OBJ_ARROW, 0, prevBarTime, ask);
        }
      else
        {
         int err = GetLastError();
         if(InpDebugMode) PrintFormat("Long order failed. GetLastError=%d. TradeResultRetcode=%d", err, trade.ResultRetcode());
        }
     }

   if(shortSignal)
     {
      if(HasPosition(POSITION_TYPE_SELL))
        {
         if(InpDebugMode) Print("Already short - skipping new short entry.");
         return;
        }

      if(HasPosition(POSITION_TYPE_BUY))
        {
         if(InpDebugMode) Print("Closing existing long position before short entry.");
         if(!trade.PositionClose(_Symbol))
            if(InpDebugMode) Print("Failed to close long position. Error: ", GetLastError());
        }

      double sl_price = NormalizeDouble(bid + stop_distance_price, digits);
      double actual_distance = sl_price - bid;
      if(actual_distance < min_stop_price && !InpForceTrade)
        {
         if(InpDebugMode) PrintFormat("Computed SL distance %.8g < broker min %.8g. Skipping short.", actual_distance, min_stop_price);
         return;
        }

      trade.SetExpertMagicNumber((ulong)InpMagicNumber);
      bool ok = trade.Sell(final_volume, NULL, 0.0, sl_price, 0.0, "EMA Short");
      if(ok)
        {
         if(InpDebugMode) PrintFormat("Short opened: volume=%.3f SL=%.8g (maxLoss%%=%.2f)", final_volume, sl_price, InpMaxLossPct*100.0);
         if(InpDebugMode) ObjectCreate(0, "Short_"+IntegerToString((int)TimeCurrent()), OBJ_ARROW, 0, prevBarTime, bid);
        }
      else
        {
         int err = GetLastError();
         if(InpDebugMode) PrintFormat("Short order failed. GetLastError=%d. TradeResultRetcode=%d", err, trade.ResultRetcode());
        }
     }
  }
//+------------------------------------------------------------------+
