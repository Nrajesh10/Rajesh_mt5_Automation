#include <Trade\Trade.mqh>
CTrade trade;

input int    emaPeriod = 21;
input double lotSize   = 0.1;

int emaHandle;
double emaArr[2];

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   emaHandle = iMA(_Symbol, _Period, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if (emaHandle == INVALID_HANDLE) {
      Print("Failed to create EMA handle");
      return INIT_FAILED;
   }
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // Get current and previous EMA values
   if (CopyBuffer(emaHandle, 0, 0, 2, emaArr) != 2) {
      Print("Failed to copy EMA values");
      return;
   }
   
   double emaCurr = emaArr[0];
   double emaPrev = emaArr[1];
   double priceCurr = SymbolInfoDouble(_Symbol, SYMBOL_BID); // You can also use Ask as needed
   double pricePrev = iClose(_Symbol, _Period, 1);

   bool crossUp   = pricePrev <= emaPrev && priceCurr > emaCurr;
   bool crossDown = pricePrev >= emaPrev && priceCurr < emaCurr;

   if (PositionsTotal() == 0) {
      if (crossUp) {
         if (!trade.Buy(lotSize, NULL, 0, 0, 0, "Buy on EMA21 Cross")) {
            Print("Buy error: ", GetLastError());
         }
      }
      else if (crossDown) {
         if (!trade.Sell(lotSize, NULL, 0, 0, 0, "Sell on EMA21 Cross")) {
            Print("Sell error: ", GetLastError());
         }
      }
   }
}
