//+------------------------------------------------------------------+
//|                            EMA_41_OrderBlocks.mq5                |
//|   Custom EMA + Consolidation Zones + Order Block Detection       |
//+------------------------------------------------------------------+
#property copyright "Your Name"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 3
#property indicator_plots   3

//--- EMA Plot
#property indicator_label1  "EMA"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrDodgerBlue
#property indicator_width1  2

//--- Bullish Order Block Arrows
#property indicator_label2  "BullishOB"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrLime
#property indicator_width2  2
#property indicator_style2  STYLE_SOLID

//--- Bearish Order Block Arrows
#property indicator_label3  "BearishOB"
#property indicator_type3   DRAW_ARROW
#property indicator_color3  clrRed
#property indicator_width3  2
#property indicator_style3  STYLE_SOLID

//--- Inputs
input int      InpEMAPeriod      = 41;              // EMA period
input ENUM_APPLIED_PRICE InpAppliedPrice = PRICE_CLOSE; 
input int      ConsolidationBars = 10;              // Bars to confirm consolidation
input double   ConsolidationRange = 0.002;          // Max range (as fraction of price)
input double   OB_MinMoveFactor  = 2.0;             // Factor for strong move definition

//--- Buffers
double EMA_Buffer[];
double BullishOB[];
double BearishOB[];

//--- Handle
int ema_handle;

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   SetIndexBuffer(0,EMA_Buffer,INDICATOR_DATA);
   SetIndexBuffer(1,BullishOB,INDICATOR_DATA);
   SetIndexBuffer(2,BearishOB,INDICATOR_DATA);

   PlotIndexSetInteger(1,PLOT_ARROW,233); // up arrow
   PlotIndexSetInteger(2,PLOT_ARROW,234); // down arrow

   ema_handle = iMA(NULL,0,InpEMAPeriod,0,MODE_EMA,InpAppliedPrice);

   if(ema_handle==INVALID_HANDLE)
   {
      Print("Failed to create EMA handle: ",GetLastError());
      return(INIT_FAILED);
   }
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Calculation                                                      |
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

   //--- Clear buffers
   ArrayInitialize(BullishOB,EMPTY_VALUE);
   ArrayInitialize(BearishOB,EMPTY_VALUE);

   //--- Detect consolidation and order blocks
   for(int i=ConsolidationBars; i<rates_total-1; i++)
   {
      // 1. Check consolidation (last ConsolidationBars bars)
      double highest = high[i];
      double lowest  = low[i];
      for(int j=0;j<ConsolidationBars;j++)
      {
         if(high[i-j] > highest) highest = high[i-j];
         if(low[i-j] < lowest)   lowest  = low[i-j];
      }
      double range = (highest-lowest)/close[i];
      bool consolidation = (range < ConsolidationRange);

      // 2. If consolidation, check for breakout and order block
      if(consolidation)
      {
         // Bullish breakout?
         if(close[i+1] > highest && (close[i+1]-open[i+1]) > OB_MinMoveFactor*range*close[i])
         {
            // Mark last bearish candle as bullish OB
            for(int k=0;k<ConsolidationBars;k++)
            {
               if(close[i-k]<open[i-k]) // bearish candle
               {
                  BullishOB[i-k] = low[i-k];
                  break;
               }
            }
         }

         // Bearish breakout?
         if(close[i+1] < lowest && (open[i+1]-close[i+1]) > OB_MinMoveFactor*range*close[i])
         {
            // Mark last bullish candle as bearish OB
            for(int k=0;k<ConsolidationBars;k++)
            {
               if(close[i-k]>open[i-k]) // bullish candle
               {
                  BearishOB[i-k] = high[i-k];
                  break;
               }
            }
         }
      }
   }

   return(rates_total);
}
