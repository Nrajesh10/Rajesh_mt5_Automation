//+------------------------------------------------------------------+
//|                                         EMA_Custom.mq5           |
//|            Custom Indicator with Configurable EMA Parameters     |
//+------------------------------------------------------------------+
#property copyright "Your Name"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1

//--- plot properties
#property indicator_label1  "EMA"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrDodgerBlue
#property indicator_style1  STYLE_SOLID
#property indicator_width1  2

//--- input parameters
input int      InpEMAPeriod   = 41;              // EMA Period
input int      InpEMAShift    = 0;               // Shift (bars)
input ENUM_APPLIED_PRICE InpAppliedPrice = PRICE_CLOSE; // Applied Price

//--- buffers
double EMA_Buffer[];

//--- handle
int ema_handle;

//+------------------------------------------------------------------+
//| Initialization                                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- set buffer
   SetIndexBuffer(0,EMA_Buffer,INDICATOR_DATA);

   //--- create EMA handle with input parameters
   ema_handle = iMA(NULL,0,InpEMAPeriod,InpEMAShift,MODE_EMA,InpAppliedPrice);

   if(ema_handle == INVALID_HANDLE)
   {
      Print("Error creating EMA handle: ", GetLastError());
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
   //--- ensure enough bars
   if(rates_total < InpEMAPeriod) return(0);

   //--- copy EMA values into buffer
   if(CopyBuffer(ema_handle,0,0,rates_total,EMA_Buffer) <= 0)
   {
      Print("Error copying EMA values: ", GetLastError());
      return(0);
   }

   return(rates_total);
}
