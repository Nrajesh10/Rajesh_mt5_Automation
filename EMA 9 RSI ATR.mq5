//+------------------------------------------------------------------+
//| EMA9_RSI_ADX_Filter.mq5                                          |
//| EMA(9) cross + RSI(14) confirmation + optional ADX(14) filter    |
//| Closes opposite position and opens new when opposite cross hits. |
//+------------------------------------------------------------------+
#property copyright "For user"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>

input int               Inp_EMA_Length      = 9;                // EMA period (fixed 9)
input ENUM_TIMEFRAMES   Inp_TF              = PERIOD_CURRENT;   // timeframe used to compute indicators
input bool              Inp_UseIntrabar     = false;            // true -> allow intrabar signals
input double            Inp_Lots            = 0.10;             // fixed lot size
input ulong             Inp_Magic           = 123456;           // magic number
input string            Inp_OrderComment    = "EMA9_RSI_ADX";   // order comment

// RSI settings
input int               Inp_RSI_Period      = 14;
input double            Inp_RSI_Threshold   = 50.0;             // >50 buy, <50 sell
input double            Inp_RSI_Buffer      = 0.5;              // small tolerance to avoid equality edge

// ADX filter (optional)
input bool              Inp_UseADX          = true;
input int               Inp_ADX_Period      = 14;
input double            Inp_ADX_Threshold   = 20.0;

// internal
int      ma_handle = INVALID_HANDLE;
int      rsi_handle = INVALID_HANDLE;
int      adx_handle = INVALID_HANDLE;
CTrade   trade;
datetime last_processed_time = 0; // avoid reprocessing same bar/time

// Helper: get current net position for Symbol()
bool GetCurrentPosition(ulong &ticket, long &pos_type)
  {
   ticket = 0;
   pos_type = -1;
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
   // create indicator handles
   ma_handle  = iMA(NULL, Inp_TF, Inp_EMA_Length, 0, MODE_EMA, PRICE_CLOSE);
   rsi_handle = iRSI(NULL, Inp_TF, Inp_RSI_Period, PRICE_CLOSE);
   if(Inp_UseADX)
      adx_handle = iADX(NULL, Inp_TF, Inp_ADX_Period);

   if(ma_handle == INVALID_HANDLE || rsi_handle == INVALID_HANDLE || (Inp_UseADX && adx_handle == INVALID_HANDLE))
     {
      Print("ERROR: failed to create one or more indicator handles. Handles => EMA=", ma_handle,
            " RSI=", rsi_handle, " ADX=", adx_handle);
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber(Inp_Magic);
   Print("EMA9_RSI_ADX initialized. EMA=", Inp_EMA_Length, " TF=", EnumToString(Inp_TF),
         " RSI=", Inp_RSI_Period, " ADX_used=", (Inp_UseADX ? "YES" : "NO"));
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Deinitialization                                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(ma_handle != INVALID_HANDLE)  IndicatorRelease(ma_handle);
   if(rsi_handle != INVALID_HANDLE) IndicatorRelease(rsi_handle);
   if(adx_handle != INVALID_HANDLE) IndicatorRelease(adx_handle);
   Print("EMA9_RSI_ADX deinitialized.");
  }

//+------------------------------------------------------------------+
//| OnTick main                                                       |
//+------------------------------------------------------------------+
void OnTick()
  {
   // need at least 2 bars on chosen TF
   MqlRates rates[];
   ArrayResize(rates,3);
   int rc = CopyRates(Symbol(), Inp_TF, 0, 3, rates);
   if(rc < 2) return;

   int inspect_index = Inp_UseIntrabar ? 0 : 1;               // 0 -> current (intrabar), 1 -> last closed bar
   datetime inspectTime = rates[inspect_index].time;
   if(inspectTime == last_processed_time) return;

   // read EMA values
   double emabuf[];
   ArrayResize(emabuf,3);
   ArraySetAsSeries(emabuf,true);
   int copiedE = CopyBuffer(ma_handle, 0, 0, 3, emabuf);
   if(copiedE <= 0)
     {
      Print("Warning: CopyBuffer for EMA failed (copied=", copiedE, ").");
      return;
     }
   double ema_value = emabuf[inspect_index];

   double bar_open  = rates[inspect_index].open;
   double bar_close = rates[inspect_index].close;

   bool bullish_cross = (bar_open < ema_value) && (bar_close > ema_value);
   bool bearish_cross = (bar_open > ema_value) && (bar_close < ema_value);

   if(!bullish_cross && !bearish_cross) return;

   // read RSI
   double rsibuf[];
   ArrayResize(rsibuf,3);
   ArraySetAsSeries(rsibuf,true);
   int copiedR = CopyBuffer(rsi_handle, 0, 0, 3, rsibuf);
   if(copiedR <= 0)
     {
      Print("Warning: CopyBuffer for RSI failed (copied=", copiedR, ").");
      return;
     }
   double rsi_value = rsibuf[inspect_index];

   // read ADX if enabled
   double adxbuf[];
   double adx_value = 0.0;
   if(Inp_UseADX)
     {
      ArrayResize(adxbuf,3);
      ArraySetAsSeries(adxbuf,true);
      int copiedA = CopyBuffer(adx_handle, 0, 0, 3, adxbuf); // buffer 0 => ADX value
      if(copiedA <= 0)
        {
         Print("Warning: CopyBuffer for ADX failed (copied=", copiedA, ").");
         return;
        }
      adx_value = adxbuf[inspect_index];
     }

   // basic confirmations
   bool rsi_ok_buy  = (rsi_value > (Inp_RSI_Threshold + Inp_RSI_Buffer));
   bool rsi_ok_sell = (rsi_value < (Inp_RSI_Threshold - Inp_RSI_Buffer));
   bool adx_ok       = (!Inp_UseADX) || (adx_value > Inp_ADX_Threshold);

   if(!( (bullish_cross && rsi_ok_buy && adx_ok) || (bearish_cross && rsi_ok_sell && adx_ok) ))
     {
      // signal failed confirmation - skip
      PrintFormat("Cross found @%s but failed confirmation: bullish=%d bearish=%d rsi=%.2f adx=%.2f",
                  TimeToString(inspectTime, TIME_DATE|TIME_SECONDS),
                  (int)bullish_cross, (int)bearish_cross, rsi_value, adx_value);
      last_processed_time = inspectTime; // still mark as processed to avoid infinite loop on same bar
      return;
     }

   last_processed_time = inspectTime;

   // check existing position
   ulong curTicket = 0;
   long curType = -1;
   bool havePos = GetCurrentPosition(curTicket, curType);
   bool haveBuy = (havePos && curType == POSITION_TYPE_BUY);
   bool haveSell = (havePos && curType == POSITION_TYPE_SELL);

   if(bullish_cross)
     {
      if(haveBuy)
        {
         Print("Bullish cross + confirmations detected but buy already present. Skipping.");
         return;
        }
      if(haveSell)
        {
         if(!trade.PositionClose((ulong)curTicket))
            Print("Warning: failed to close existing sell ticket=", curTicket, " err=", GetLastError());
         else
            Print("Closed existing sell ticket=", curTicket);
        }
      trade.SetExpertMagicNumber(Inp_Magic);
      trade.SetDeviationInPoints(20);
      bool ok = trade.Buy(Inp_Lots, NULL, 0.0, 0.0, 0.0, Inp_OrderComment);
      if(!ok) Print("Buy failed: err=", GetLastError()); else PrintFormat("Buy opened: lots=%.2f RSI=%.2f ADX=%.2f", Inp_Lots, rsi_value, adx_value);
     }
   else if(bearish_cross)
     {
      if(haveSell)
        {
         Print("Bearish cross + confirmations detected but sell already present. Skipping.");
         return;
        }
      if(haveBuy)
        {
         if(!trade.PositionClose((ulong)curTicket))
            Print("Warning: failed to close existing buy ticket=", curTicket, " err=", GetLastError());
         else
            Print("Closed existing buy ticket=", curTicket);
        }
      trade.SetExpertMagicNumber(Inp_Magic);
      trade.SetDeviationInPoints(20);
      bool ok = trade.Sell(Inp_Lots, NULL, 0.0, 0.0, 0.0, Inp_OrderComment);
      if(!ok) Print("Sell failed: err=", GetLastError()); else PrintFormat("Sell opened: lots=%.2f RSI=%.2f ADX=%.2f", Inp_Lots, rsi_value, adx_value);
     }
  }
//+------------------------------------------------------------------+
