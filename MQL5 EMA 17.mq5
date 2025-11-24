//+------------------------------------------------------------------+
//| EMA17_Cross_NoSLTP_fixed.mq5                                     |
//| EMA(17) cross strategy: no SL / no TP.                           |
//| Closes opposite position and opens new when opposite cross hits. |
//+------------------------------------------------------------------+
#property copyright "For user"
#property version   "1.11"
#property strict

#include <Trade\Trade.mqh>

input int               Inp_EMA_Length = 17;               // EMA period
input ENUM_TIMEFRAMES   Inp_TF = PERIOD_CURRENT;           // timeframe used to compute EMA
input bool              Inp_UseIntrabar = false;           // true -> allow intrabar signals (may trigger often)
input double            Inp_Lots = 0.10;                   // fixed lot size
input ulong             Inp_Magic = 123456;                // magic number
input string            Inp_OrderComment = "EMA17_NoSLTP"; // order comment

// internal
int      ma_handle = INVALID_HANDLE;
CTrade   trade;
datetime last_processed_time = 0; // used to avoid reprocessing same bar/time

//-------------------------------------------------------------------
// Helper: check if there's a net position for current symbol and return its type/ticket
// Returns true if a position exists for Symbol(), fills out ticket and pos_type
// pos_type: POSITION_TYPE_BUY or POSITION_TYPE_SELL
//-------------------------------------------------------------------
bool GetCurrentPosition(ulong &ticket, long &pos_type)
  {
   ticket = 0;
   pos_type = -1;
   // PositionSelect selects current symbol and prepares PositionGet* calls
   if(!PositionSelect(Symbol())) return(false);
   ticket = (ulong)PositionGetInteger(POSITION_TICKET);
   pos_type = (long)PositionGetInteger(POSITION_TYPE);
   return(true);
  }

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   // create iMA handle (handle form)
   ma_handle = iMA(NULL, Inp_TF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   if(ma_handle == INVALID_HANDLE)
     {
      Print("ERROR: failed to create iMA handle. EA init failed.");
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber(Inp_Magic);
   Print("EMA17_Cross_NoSLTP initialized. EMA=", Inp_EMA_Length, " TF=", EnumToString(Inp_TF));
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Deinitialization                                                  |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(ma_handle != INVALID_HANDLE) IndicatorRelease(ma_handle);
   Print("EMA17_Cross_NoSLTP deinitialized.");
  }

//+------------------------------------------------------------------+
//| OnTick main                                                       |
//+------------------------------------------------------------------+
void OnTick()
  {
   // need at least 2 bars on chosen TF
   MqlRates rates[];
   ArrayResize(rates, 3);
   int rc = CopyRates(Symbol(), Inp_TF, 0, 3, rates);
   if(rc < 2) return;

   // choose index to inspect
   int inspect_index = Inp_UseIntrabar ? 0 : 1;

   // debounce: do not reprocess same bar/time
   datetime inspectTime = rates[inspect_index].time;
   if(inspectTime == last_processed_time) return;

   // read EMA values (we only need the value at inspect_index)
   double emabuf[];
   ArrayResize(emabuf, 3);
   ArraySetAsSeries(emabuf, true);
   int copied = CopyBuffer(ma_handle, 0, 0, 3, emabuf);
   if(copied <= 0)
     {
      // abort if handle read fails (safer than trying ambiguous overloads)
      Print("Warning: CopyBuffer for EMA failed (copied=", copied, ").");
      return;
     }
   double ema_value = emabuf[inspect_index];

   // get open/close for inspected bar
   double bar_open  = rates[inspect_index].open;
   double bar_close = rates[inspect_index].close;

   // detect crosses (closed-bar style unless intrabar requested)
   bool bullish_cross = (bar_open < ema_value) && (bar_close > ema_value);
   bool bearish_cross = (bar_open > ema_value) && (bar_close < ema_value);

   // no cross -> nothing to do
   if(!bullish_cross && !bearish_cross) return;

   // set last_processed_time to avoid duplicate processing on same bar/time
   last_processed_time = inspectTime;

   // Check current net position for this symbol
   ulong curTicket = 0;
   long curType = -1;
   bool havePos = GetCurrentPosition(curTicket, curType);
   bool haveBuy = (havePos && curType == POSITION_TYPE_BUY);
   bool haveSell = (havePos && curType == POSITION_TYPE_SELL);

   // Trading logic: bullish -> ensure only buy exists, bearish -> ensure only sell exists
   if(bullish_cross)
     {
      if(haveBuy)
        {
         Print("Bullish cross detected but buy already present. Skipping.");
         return;
        }

      // close existing sell if any
      if(haveSell)
        {
         if(!trade.PositionClose((ulong)curTicket))
            Print("Warning: failed to close existing sell ticket=", curTicket, " err=", GetLastError());
         else
            Print("Closed existing sell ticket=", curTicket);
        }

      // open buy market order with NO SL/TP
      trade.SetExpertMagicNumber(Inp_Magic);
      trade.SetDeviationInPoints(20);
      bool ok = trade.Buy(Inp_Lots, NULL, 0.0, 0.0, 0.0, Inp_OrderComment);
      if(!ok) Print("Buy failed: err=", GetLastError());
      else Print("Buy opened: lots=", DoubleToString(Inp_Lots,2));
     }
   else if(bearish_cross)
     {
      if(haveSell)
        {
         Print("Bearish cross detected but sell already present. Skipping.");
         return;
        }

      // close existing buy if any
      if(haveBuy)
        {
         if(!trade.PositionClose((ulong)curTicket))
            Print("Warning: failed to close existing buy ticket=", curTicket, " err=", GetLastError());
         else
            Print("Closed existing buy ticket=", curTicket);
        }

      // open sell market order with NO SL/TP
      trade.SetExpertMagicNumber(Inp_Magic);
      trade.SetDeviationInPoints(20);
      bool ok = trade.Sell(Inp_Lots, NULL, 0.0, 0.0, 0.0, Inp_OrderComment);
      if(!ok) Print("Sell failed: err=", GetLastError());
      else Print("Sell opened: lots=", DoubleToString(Inp_Lots,2));
     }
  }
//+------------------------------------------------------------------+
