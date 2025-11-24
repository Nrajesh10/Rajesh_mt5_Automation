//+------------------------------------------------------------------+
//| Expert Advisor: Single EMA Trend Align                          |
//| Converts TradingView strategy to MQL5                            |
//+------------------------------------------------------------------+
#property strict
input int emaPeriod = 8;               // EMA period
input double lotSize = 0.1;            // Trade size
input ENUM_TIMEFRAMES tf = PERIOD_M5;  // Timeframe
input int slippage = 3;

int emaHandle;
double emaValue[];
datetime lastTradeTime = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   emaHandle = iMA(_Symbol, tf, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(emaHandle == INVALID_HANDLE)
   {
      Print("Error creating EMA handle");
      return(INIT_FAILED);
   }
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   if (!IsNewBar()) return;  // Ensure trading only once per candle

   // Get latest EMA value
   if(CopyBuffer(emaHandle, 0, 0, 2, emaValue) < 2)
   {
      Print("Failed to get EMA values");
      return;
   }

   double prevClose = iClose(_Symbol, tf, 1);
   double currClose = iClose(_Symbol, tf, 0);
   double prevOpen  = iOpen(_Symbol, tf, 1);
   double currOpen  = iOpen(_Symbol, tf, 0);
   double emaPrev   = emaValue[1];
   double emaCurr   = emaValue[0];

   // Check if we already traded this bar
   static datetime lastBarTime = 0;
   datetime currBarTime = iTime(_Symbol, tf, 0);
   if (currBarTime == lastBarTime) return;
   lastBarTime = currBarTime;

   // Check current positions
   bool hasLong = PositionSelect(_Symbol) && PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   bool hasShort = PositionSelect(_Symbol) && PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL;

   // Logic: price crosses above EMA (bullish)
   if(currClose > emaCurr && currOpen < emaCurr)
   {
      if(hasShort) ClosePosition();
      if(!hasLong) OpenTrade(ORDER_TYPE_BUY);
   }

   // Logic: price crosses below EMA (bearish)
   else if(currClose < emaCurr && currOpen > emaCurr)
   {
      if(hasLong) ClosePosition();
      if(!hasShort) OpenTrade(ORDER_TYPE_SELL);
   }
}

//+------------------------------------------------------------------+
//| Open Buy/Sell Trade                                              |
//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE type)
{
   double price = (type == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl = 0; // Add SL logic if needed
   double tp = 0; // Add TP logic if needed

   MqlTradeRequest request;
   MqlTradeResult result;
   ZeroMemory(request);
   ZeroMemory(result);

   request.action   = TRADE_ACTION_DEAL;
   request.symbol   = _Symbol;
   request.volume   = lotSize;
   request.type     = type;
   request.price    = price;
   request.sl       = sl;
   request.tp       = tp;
   request.deviation= slippage;
   request.magic    = 123456;
   request.type_filling = ORDER_FILLING_IOC;

   if(!OrderSend(request, result))
      Print("OrderSend failed: ", result.retcode);
   else
      Print("Order placed: ", type == ORDER_TYPE_BUY ? "BUY" : "SELL");
}

//+------------------------------------------------------------------+
//| Close Existing Position                                          |
//+------------------------------------------------------------------+
void ClosePosition()
{
   if(!PositionSelect(_Symbol)) return;

   ulong ticket = PositionGetInteger(POSITION_TICKET);
   double volume = PositionGetDouble(POSITION_VOLUME);
   ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)PositionGetInteger(POSITION_TYPE);
   ENUM_ORDER_TYPE closeType = (type == ORDER_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   double price = (closeType == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);

   MqlTradeRequest request;
   MqlTradeResult result;
   ZeroMemory(request);
   ZeroMemory(result);

   request.action   = TRADE_ACTION_DEAL;
   request.symbol   = _Symbol;
   request.volume   = volume;
   request.type     = closeType;
   request.price    = price;
   request.deviation= slippage;
   request.position = ticket;
   request.magic    = 123456;
   request.type_filling = ORDER_FILLING_IOC;

   if(!OrderSend(request, result))
      Print("Close failed: ", result.retcode);
   else
      Print("Closed position");
}

//+------------------------------------------------------------------+
//| Check for New Bar                                                |
//+------------------------------------------------------------------+
bool IsNewBar()
{
   static datetime lastBar = 0;
   datetime currBar = iTime(_Symbol, tf, 0);
   if(currBar != lastBar)
   {
      lastBar = currBar;
      return true;
   }
   return false;
}
