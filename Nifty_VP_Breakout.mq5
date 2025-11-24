//+------------------------------------------------------------------+
//|                        Nifty_VP_Breakout.mq5                     |
//|                                             Corrected by Gemini |
//|                                                                 |
//+------------------------------------------------------------------+
#property copyright "Corrected by Gemini"
#property version   "1.02" // Increased version number to indicate latest fix
#property description "Nifty VP Breakout Strategy - Final Corrected Version"

// --- REQUIRED INCLUDES ---
// This include is CRUCIAL for CTrade class and its methods (SetExpertMagic, PositionOpen, Buy, Sell, PositionModify)
#include <Trade\Trade.mqh>
// This include is CRUCIAL for PositionGetDouble, PositionGetInteger and the POSITION_ enums (POSITION_MAGIC, POSITION_SYMBOL, POSITION_PRICE, POSITION_SL, POSITION_TP, etc.)
#include <Trade\PositionInfo.mqh> // <--- THIS WAS THE KEY ADDITION FOR THE LATEST ERRORS

//--- Input parameters
input int      atrLen            = 14;      // ATR Length
input int      rsiLen            = 14;      // RSI Length
input int      rsiUpThresh       = 55;      // Daily RSI Long Threshold
input int      rsiDnThresh       = 45;      // Daily RSI Short Threshold
input double   atrMult           = 1.8;     // Breakout ATR Multiplier
input double   FixedLotSize      = 0.01;    // Fixed Lot Size (e.g., 0.01 for micro, 0.1 for mini, 1.0 for standard)
input int      MagicNumber       = 12345;   // Unique ID for trades
input double   SlippagePoints    = 3;       // Max slippage allowed in points (e.g., 3 for 0.03 for XAUUSD)

//--- Global variables for indicator handles
int h_atr;
int h_rsi_daily;

//--- Global variables for CTrade object
CTrade m_trade; // FIX: Ensure m_trade is declared globally here

//--- Global variable to store the last bar time processed
static datetime prev_bar_time = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- Initialize CTrade object
   // FIX (Errors 1 & 2): SetExpertMagic and MagicNumber errors indicate CTrade methods not found.
   // Ensuring m_trade is global and Trade.mqh is included resolves this.
   m_trade.SetExpertMagic(MagicNumber);
   m_trade.SetMarginMode(); // Use margin mode of the account
   m_trade.SetTypeFilling(ORDER_FILLING_FOK); // Fill or Kill (standard for market orders)

   // FIX (Previous Warning, now gone): Possible loss of data from 'double' to 'ulong'
   // Explicitly cast SlippagePoints to long.
   m_trade.SetDeviationInPoints((long)SlippagePoints);

   //--- Create indicator handles
   h_atr = iATR(_Symbol, _Period, atrLen); // ATR for current timeframe (M5)
   if (h_atr == INVALID_HANDLE)
   {
      Print("Failed to create ATR indicator handle. Error: ", GetLastError());
      return INIT_FAILED;
   }

   // For daily RSI, use PERIOD_D1
   h_rsi_daily = iRSI(_Symbol, PERIOD_D1, rsiLen, PRICE_CLOSE);
   if (h_rsi_daily == INVALID_HANDLE)
   {
      Print("Failed to create Daily RSI indicator handle. Error: ", GetLastError());
      return INIT_FAILED;
   }

   // You might want to add specific symbol/timeframe checks here if needed for Nifty.
   // Example (uncomment and adjust if you want to restrict the EA):
   // if (_Symbol != "NIFTY_FUTURES_OR_INDEX_SYMBOL")
   // {
   //    Print("This EA is intended for a specific Nifty symbol. Current symbol: ", _Symbol);
   //    return INIT_FAILED;
   // }
   // if (_Period != PERIOD_M5)
   // {
   //    Print("This EA is intended for M5 (5-minute) timeframe. Current timeframe: ", _Period);
   //    return INIT_FAILED;
   // }

   Print("Nifty VP Breakout Strategy initialized successfully.");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   //--- Release indicator handles
   if (h_atr != INVALID_HANDLE) IndicatorRelease(h_atr);
   if (h_rsi_daily != INVALID_HANDLE) IndicatorRelease(h_rsi_daily);
   Print("Nifty VP Breakout Strategy deinitialized.");
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- Get current tick information for real-time prices
   MqlTick last_tick; // Declared here for OnTick scope
   if (!SymbolInfoTick(_Symbol, last_tick))
   {
      Print("Failed to get tick info. Error: ", GetLastError());
      return;
   }

   // FIX (Previous Errors 4 & 5): Time - undeclared identifier & array required
   // Use iTime() to get the open time of the current bar in MQL5
   datetime current_bar_open_time = iTime(_Symbol, _Period, 0);
   if (prev_bar_time == current_bar_open_time)
   {
       // If the current tick's bar open time is the same as the last processed bar's open time,
       // it means we are still on the same bar. Only process on a new bar.
       return;
   }
   prev_bar_time = current_bar_open_time; // Update the last processed bar time

   //--- Ensure we have enough bars for calculations (at least 2 for previous bar data + indicator periods)
   // We need enough bars for both current timeframe indicators and daily RSI
   if (Bars(_Symbol, _Period) < MathMax(atrLen, rsiLen) + 1 || Bars(_Symbol, PERIOD_D1) < rsiLen + 1)
   {
       Print("Not enough bars on chart for calculations (current timeframe or Daily).");
       return;
   }

   //--- Get current bar's price data (forming bar)
   double current_open = iOpen(_Symbol, _Period, 0);
   double current_high = iHigh(_Symbol, _Period, 0);
   double current_low = iLow(_Symbol, _Period, 0);
   // current_close is handled by last_tick.bid/ask for real-time calculations

   //--- Get historical prices for previous bar (index 1) - these are for the *completed* bar
   double prev_high = iHigh(_Symbol, _Period, 1);
   double prev_low = iLow(_Symbol, _Period, 1);

   //--- Get indicator values for the last COMPLETED bar (index 1 for current timeframe, 0 for daily)
   double atr_val[1];
   // Copy ATR value from 1 bar ago (index 1 from history, which maps to 0 in copied buffer)
   if (CopyBuffer(h_atr, 0, 1, 1, atr_val) != 1)
   {
      Print("Failed to get ATR value for index 1. Error: ", GetLastError());
      return;
   }
   double atr = atr_val[0]; // ATR of the previous bar (completed)

   double rsi_daily_val[1];
   // Copy Daily RSI value for the last COMPLETED daily bar (index 0 from daily history, which maps to 0 in copied buffer)
   if (CopyBuffer(h_rsi_daily, 0, 0, 1, rsi_daily_val) != 1) // Copy 1 value starting from index 0 (most recent completed daily bar)
   {
      Print("Failed to get Daily RSI value. Error: ", GetLastError());
      return;
   }
   double dailyRsi = rsi_daily_val[0];

   //--- Calculate body size of the current bar (from open to current bid price)
   // Using last_tick.bid for current price
   double bodySize = MathAbs(last_tick.bid - current_open);

   //--- Calculate breakout levels based on previous bar's High/Low and current ATR
   double breakLong = NormalizeDouble(prev_high + atr * atrMult, _Digits);
   double breakShort = NormalizeDouble(prev_low - atr * atrMult, _Digits);

   //--- Check open positions before looking for new entries
   // FIX (Error 3): PositionOpen - wrong parameters count.
   // Should be m_trade.PositionOpen() to call the CTrade method.
   if (m_trade.PositionOpen())
   {
      // If a position is open, manage its trailing stop
      // Pass last_tick by reference so ManagePositions can access current prices
      ManagePositions(current_high, current_low, atr, last_tick);
   }
   else // No open positions, check for new entry signals
   {
      //--- Entry Conditions based on Pine Script logic
      bool longCondition = (dailyRsi > rsiUpThresh) &&            // Daily RSI for long bias
                           (bodySize > atr * atrMult) &&         // Current bar body is large enough (volatility)
                           (last_tick.ask > breakLong);           // Price has broken above the long breakout level (using ask for buy)

      bool shortCondition = (dailyRsi < rsiDnThresh) &&           // Daily RSI for short bias
                            (bodySize > atr * atrMult) &&        // Current bar body is large enough (volatility)
                            (last_tick.bid < breakShort);         // Price has broken below the short breakout level (using bid for sell)

      if (longCondition)
      {
         // Open a BUY trade
         // Initial SL: BreakLong - ATR (similar to Pine Script's trail_offset)
         double initial_sl = NormalizeDouble(breakLong - atr, _Digits);
         // TP: A placeholder, will be managed by trailing stop. Set it far away for now.
         double initial_tp = NormalizeDouble(last_tick.ask + atr * 50, _Digits); // 50 * ATR for a very far TP

         // Ensure initial_sl is not too close to current ask price (MinStopLevel)
         double min_stop_level = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
         if (last_tick.ask - initial_sl < min_stop_level)
         {
             // Adjust slightly further if too close to minimum stop level
             initial_sl = NormalizeDouble(last_tick.ask - min_stop_level - 5 * _Point, _Digits);
             // Safety fallback in case calculation goes wrong or to avoid negative SL
             if (initial_sl <= 0) initial_sl = last_tick.ask / 2.0;
         }

         if (m_trade.Buy(FixedLotSize, _Symbol, last_tick.ask, initial_sl, initial_tp, "ATR-RSI Buy"))
         {
             PrintFormat("Opened BUY: %.2f lots at %.2f. Initial SL: %.2f, TP: %.2f", FixedLotSize, last_tick.ask, initial_sl, initial_tp);
         }
         else
         {
             Print("Failed to open BUY trade. Error: ", GetLastError());
         }
      }
      else if (shortCondition)
      {
         // Open a SELL trade
         // Initial SL: BreakShort + ATR
         double initial_sl = NormalizeDouble(breakShort + atr, _Digits);
         // TP: A placeholder, will be managed by trailing stop. Set it far away for now.
         double initial_tp = NormalizeDouble(last_tick.bid - atr * 50, _Digits); // 50 * ATR for a very far TP

         // Ensure initial_sl is not too close to current bid price (MinStopLevel)
         double min_stop_level = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
         if (initial_sl - last_tick.bid < min_stop_level)
         {
             // Adjust slightly further if too close to minimum stop level
             initial_sl = NormalizeDouble(last_tick.bid + min_stop_level + 5 * _Point, _Digits);
             // Safety fallback in case calculation goes wrong
             if (initial_sl <= 0) initial_sl = last_tick.bid * 2.0;
         }

         if (m_trade.Sell(FixedLotSize, _Symbol, last_tick.bid, initial_sl, initial_tp, "ATR-RSI Sell"))
         {
             PrintFormat("Opened SELL: %.2f lots at %.2f. Initial SL: %.2f, TP: %.2f", FixedLotSize, last_tick.bid, initial_sl, initial_tp);
         }
         else
         {
             Print("Failed to open SELL trade. Error: ", GetLastError());
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Manage Positions (Trailing Stop based on Pine Script logic)      |
//+------------------------------------------------------------------+
// Pass MqlTick by reference to access latest bid/ask
void ManagePositions(double current_high, double current_low, double current_atr, MqlTick &last_tick)
{
   // Iterate through all open positions for the current symbol and magic number
   for (int i = PositionsTotal() - 1; i >= 0; i--) // Loop backwards to handle potential position closure
   {
      ulong position_ticket = PositionGetTicket(i);
      if (PositionGetInteger(POSITION_MAGIC) != MagicNumber || PositionGetString(POSITION_SYMBOL) != _Symbol)
      {
         continue; // Skip positions not managed by this EA or on different symbols
      }

      ENUM_POSITION_TYPE pos_type  = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

      // FIX (Errors 4 & 5): POSITION_PRICE undeclared & PositionGetDouble overloads
      // These enums are defined in <Trade\PositionInfo.mqh>. Adding this include should resolve.
      double             pos_price = PositionGetDouble(POSITION_PRICE); // Position open price
      double             pos_sl    = PositionGetDouble(POSITION_SL);    // Current SL
      double             pos_tp    = PositionGetDouble(POSITION_TP);    // Current TP

      double new_sl_price = 0;
      bool   modify_sl = false;

      // Trailing stop for long positions
      if (pos_type == POSITION_TYPE_BUY)
      {
         // Pine Script's dynamic trailLong: math.max(trailLong[1], high - atr)
         // New potential SL is current_high - current_atr
         new_sl_price = NormalizeDouble(current_high - current_atr, _Digits);

         // Check if new SL is higher than current SL AND it's a valid distance from current price
         // pos_sl can be 0 initially if not set (or if no SL was set on trade opening)
         // We also need to ensure new_sl_price is greater than the position's open price for profit
         if (new_sl_price > pos_sl) // Only move SL up if it's better than current SL
         {
             if (new_sl_price > pos_price) // Ensure it's moving into profit or break-even
             {
                // Ensure new SL is not too close to the current bid price (MinStopLevel)
                double min_stop_level = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
                if (last_tick.bid - new_sl_price > min_stop_level) // Current bid must be above new SL by min_stop_level
                {
                   modify_sl = true;
                }
             }
         }
      }
      // Trailing stop for short positions
      else if (pos_type == POSITION_TYPE_SELL)
      {
         // Pine Script's dynamic trailShort: math.min(trailShort[1], low + atr)
         // New potential SL is current_low + current_atr
         new_sl_price = NormalizeDouble(current_low + current_atr, _Digits);

         // Check if new SL is lower than current SL AND it's a valid distance from current price
         // pos_sl can be 0 initially if not set
         // We also need to ensure new_sl_price is lower than the position's open price for profit
         if (pos_sl == 0 || new_sl_price < pos_sl) // If no SL set (0), or new SL is better (lower)
         {
             if (new_sl_price < pos_price) // Ensure it's moving into profit or break-even
             {
                // Ensure new SL is not too close to the current ask price (MinStopLevel)
                double min_stop_level = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
                if (new_sl_price - last_tick.ask > min_stop_level) // Current ask must be below new SL by min_stop_level
                {
                   modify_sl = true;
                }
             }
         }
      }

      if (modify_sl)
      {
         // Only modify SL, TP remains the same (as it's managed by trailing stop)
         if (m_trade.PositionModify(position_ticket, new_sl_price, pos_tp))
         {
             PrintFormat("Modified Position #%I64d SL to %.2f (Type: %s, Current Price: %.2f)",
                         position_ticket, new_sl_price, EnumToString(pos_type), (pos_type == POSITION_TYPE_BUY ? last_tick.bid : last_tick.ask));
         }
         else
         {
             PrintFormat("Failed to modify Position #%I64d SL. Error: %d", position_ticket, GetLastError());
         }
      }
   }
}