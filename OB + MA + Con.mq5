//+------------------------------------------------------------------+
//|                EMA_41_Consolidation_OrderBlocks.mq5              |
//|     EMA + Consolidation Zones + Order Blocks with Rectangles     |
//+------------------------------------------------------------------+
#property copyright "Your Name"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1

//--- EMA Plot
#property indicator_label1  "EMA"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrDodgerBlue
#property indicator_width1  2

//--- Inputs
input int      InpEMAPeriod      = 41;              // EMA period
input ENUM_APPLIED_PRICE InpAppliedPrice = PRICE_CLOSE; 
input int      ConsolidationBars = 10;              // Bars to confirm consolidation
input double   ConsolidationRange = 0.002;          // Max range (as fraction of price)
input double   OB_MinMoveFactor  = 2.0;             // Factor for strong move definition

//--- Buffers
double EMA_Buffer[];

//--- Handle
int ema_handle;

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- Set EMA buffer
   SetIndexBuffer(0,EMA_Buffer,INDICATOR_DATA);

   //--- Create EMA handle
   ema_handle = iMA(NULL,0,InpEMAPeriod,0,MODE_EMA,InpAppliedPrice);
   if(ema_handle==INVALID_HANDLE)
   {
      Print("Failed to create EMA handle: ",GetLastError());
      return(INIT_FAILED);
   }

   IndicatorSetString(INDICATOR_SHORTNAME,
      "EMA("+string(InpEMAPeriod)+") + OBs");

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Clear all drawn rectangles                                       |
//+------------------------------------------------------------------+
void ClearObjects()
{
   int total=ObjectsTotal(0,0,-1);
   for(int i=total-1;i>=0;i--)
   {
      string name=ObjectName(0,i,0,-1);
      if(StringFind(name,"OB_RECT_")>=0 || StringFind(name,"CONS_RECT_")>=0)
         ObjectDelete(0,name);
   }
}

//+------------------------------------------------------------------+
//| OnCalculate                                                      |
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
{
   if(rates_total < InpEMAPeriod+ConsolidationBars) return(0);

   //--- Copy EMA values
   if(CopyBuffer(ema_handle,0,0,rates_total,EMA_Buffer)<=0)
   {
      Print("Error copying EMA values: ",GetLastError());
      return(0);
   }

   //--- Clear old rectangles
   ClearObjects();

   int obj_id = 0;

   //--- Detect consolidation and order blocks
   for(int i=ConsolidationBars; i<rates_total-2; i++)
   {
      // 1. Consolidation detection
      double highest = high[i];
      double lowest  = low[i];
      for(int j=0;j<ConsolidationBars;j++)
      {
         if(high[i-j] > highest) highest = high[i-j];
         if(low[i-j] < lowest)   lowest  = low[i-j];
      }
      double range = (highest-lowest)/close[i];
      bool consolidation = (range < ConsolidationRange);

      if(consolidation)
      {
         // Draw consolidation zone rectangle
         string cons_name = "CONS_RECT_"+IntegerToString(obj_id++);
         ObjectCreate(0,cons_name,OBJ_RECTANGLE,0,time[i-ConsolidationBars],highest,time[i],lowest);
         ObjectSetInteger(0,cons_name,OBJPROP_COLOR,clrSilver);
         ObjectSetInteger(0,cons_name,OBJPROP_STYLE,STYLE_DOT);
         ObjectSetInteger(0,cons_name,OBJPROP_WIDTH,1);
         ObjectSetInteger(0,cons_name,OBJPROP_BACK,true);

         // 2. Breakout detection
         if(close[i+1] > highest && (close[i+1]-open[i+1]) > OB_MinMoveFactor*range*close[i])
         {
            // Bullish Order Block: last bearish candle
            for(int k=0;k<ConsolidationBars;k++)
            {
               if(close[i-k]<open[i-k])
               {
                  string ob_name = "OB_RECT_"+IntegerToString(obj_id++);
                  ObjectCreate(0,ob_name,OBJ_RECTANGLE,0,
                               time[i-k],high[i-k],
                               time[i-k+1],low[i-k]);
                  ObjectSetInteger(0,ob_name,OBJPROP_COLOR,clrLime);
                  ObjectSetInteger(0,ob_name,OBJPROP_STYLE,STYLE_SOLID);
                  ObjectSetInteger(0,ob_name,OBJPROP_WIDTH,2);
                  ObjectSetInteger(0,ob_name,OBJPROP_BACK,false);
                  break;
               }
            }
         }

         if(close[i+1] < lowest && (open[i+1]-close[i+1]) > OB_MinMoveFactor*range*close[i])
         {
            // Bearish Order Block: last bullish candle
            for(int k=0;k<ConsolidationBars;k++)
            {
               if(close[i-k]>open[i-k])
               {
                  string ob_name = "OB_RECT_"+IntegerToString(obj_id++);
                  ObjectCreate(0,ob_name,OBJ_RECTANGLE,0,
                               time[i-k],high[i-k],
                               time[i-k+1],low[i-k]);
                  ObjectSetInteger(0,ob_name,OBJPROP_COLOR,clrRed);
                  ObjectSetInteger(0,ob_name,OBJPROP_STYLE,STYLE_SOLID);
                  ObjectSetInteger(0,ob_name,OBJPROP_WIDTH,2);
                  ObjectSetInteger(0,ob_name,OBJPROP_BACK,false);
                  break;
               }
            }
         }
      }
   }

   return(rates_total);
}

