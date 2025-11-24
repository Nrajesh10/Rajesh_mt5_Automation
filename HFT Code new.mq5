//+------------------------------------------------------------------+
//|                                    HFT_Hybrid_Framework_v1.4.mq5 |
//|                      Copyright 2025, Senior Quant Strategist |
//|                                             No-URL-Provided |
//+------------------------------------------------------------------+
#property copyright "Copyright 2025, Senior Quant Strategist"
#property link      "No-URL-Provided"
#property version   "1.40"
#property strict

// --- MACROS for performance ---
#define  BUFFER_SIZE 512 // Must be a power of 2 for bitwise AND to work as a fast modulo
#define  BUFFER_MASK (BUFFER_SIZE - 1)

//+------------------------------------------------------------------+
//| Input Parameters                                                 |
//+------------------------------------------------------------------+
input group           "Risk Management";
input double          MaxDrawdownPercent       = 1.5;     // Max daily drawdown percentage (e.g., 1.5 for 1.5%)
input int             MaxOpenTradeCount        = 1;       // Maximum number of open trades
input double          LotSizePercent           = 0.5;     // Position size as a percentage of account equity

input group           "Market Filters";
input double          MinimumVolatilityPips    = 0.5;     // Minimum price range (in pips) over the last 250ms
input double          MaximumSpreadPips        = 1.0;     // Maximum allowed spread (in pips) to consider trading

input group           "Microstructure Thresholds";
input double          PriceSpikePips           = 0.3;     // Price move (in pips) to trigger analysis
input int             LowParticipationThreshold= 5;       // Tick count threshold for a "thin" market move (Mean Reversion)
input int             HighParticipationThreshold= 20;     // Tick count threshold for a "strong" market move (Momentum)

input group           "Execution Parameters";
input double          BaseSLPips               = 2.0;     // Base Stop Loss in pips
input double          BaseTPPips               = 1.5;     // Base Take Profit in pips
input ulong           MagicNumber              = 1337;    // EA Magic Number

//+------------------------------------------------------------------+
//| Global Variables (for speed and state management)                |
//+------------------------------------------------------------------+
static bool   g_trading_enabled = true;
static double g_start_of_day_equity = 0;
static MqlTick g_tick_history[BUFFER_SIZE];
static ulong   g_tick_counter = 0;
static ulong   g_last_tick_time_msc = 0;
static double g_point_value;
static double g_min_volatility_threshold;
static double g_max_spread_threshold;
static double g_price_spike_threshold;
static string g_symbol;

//+------------------------------------------------------------------+
//| Forward declarations for helper functions                        |
//+------------------------------------------------------------------+
bool GetPriceAtTime(ulong target_time_msc, out double &price);
int  GetTickCountOverTime(ulong time_range_msc);
bool GetPriceRangeOverTime(ulong time_range_msc, out double &high, out double &low);

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   g_symbol = Symbol();
   g_point_value = SymbolInfoDouble(g_symbol, SYMBOL_POINT);
   g_min_volatility_threshold = MinimumVolatilityPips * 10 * g_point_value;
   g_max_spread_threshold = MaximumSpreadPips * 10 * g_point_value;
   g_price_spike_threshold = PriceSpikePips * 10 * g_point_value;
   g_start_of_day_equity = AccountInfoDouble(ACCOUNT_EQUITY);
   g_trading_enabled = true;
   Comment("HFT Hybrid Framework Initialized.\nTrading Enabled: ", g_trading_enabled);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Comment("HFT Hybrid Framework Deinitialized.");
}

//+------------------------------------------------------------------+
//| Expert tick function (The Main HFT Loop)                         |
//+------------------------------------------------------------------+
void OnTick()
{
   UpdateTickHistory();
   if(!CheckRiskBoundaries()) return;
   if(!CheckMarketConditions()) return;
   AnalyzeMicrostructure();
}

//+------------------------------------------------------------------+
//| MODULE: Tick History Management                                  |
//+------------------------------------------------------------------+
void UpdateTickHistory()
{
   MqlTick incoming_ticks[];
   int ticks_copied = CopyTicksRange(g_symbol, incoming_ticks, COPY_TICKS_ALL, g_last_tick_time_msc + 1, MQL5_TIME_MSC);

   if(ticks_copied > 0)
   {
      for(int i = 0; i < ticks_copied; i++)
      {
         g_tick_history[g_tick_counter++ & BUFFER_MASK] = incoming_ticks[i];
      }
      g_last_tick_time_msc = incoming_ticks[ticks_copied - 1].time_msc;
   }
}

//+------------------------------------------------------------------+
//| NODE 1: Risk Management                                          |
//+------------------------------------------------------------------+
bool CheckRiskBoundaries()
{
   if(!g_trading_enabled) return false;

   if(AccountInfoDouble(ACCOUNT_EQUITY) < (g_start_of_day_equity * (1.0 - MaxDrawdownPercent / 100.0)) || PositionsTotal() >= MaxOpenTradeCount)
   {
      g_trading_enabled = false;
      FlattenAllPositions();
      Comment("KILL SWITCH ACTIVATED: Risk boundaries breached. Trading disabled for the day.");
      return false;
   }
   return true;
}

void FlattenAllPositions()
{
   MqlTradeRequest request = {};
   MqlTradeResult  result = {};
   request.action = TRADE_ACTION_DEAL;
   request.symbol = g_symbol;
   request.magic = MagicNumber;
   
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(PositionGetSymbol(i) == g_symbol)
      {
         long pos_type = PositionGetInteger(POSITION_TYPE);
         request.type = (pos_type == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
         request.position = PositionGetInteger(POSITION_TICKET);
         request.volume = PositionGetDouble(POSITION_VOLUME);
         request.price = SymbolInfoDouble(g_symbol, (pos_type == POSITION_TYPE_BUY) ? SYMBOL_BID : SYMBOL_ASK);
         if(!OrderSendAsync(request, result))
         {
            Print("Async flatten position failed! Error: ", GetLastError());
         }
      }
   }
}

//+------------------------------------------------------------------+
//| NODE 2: Market Filters                                           |
//+------------------------------------------------------------------+
bool CheckMarketConditions()
{
   if(g_tick_counter < 100) return false;

   double current_spread = SymbolInfoDouble(g_symbol, SYMBOL_ASK) - SymbolInfoDouble(g_symbol, SYMBOL_BID);
   if(current_spread > g_max_spread_threshold) return false;

   double high = 0, low = 0;
   if(!GetPriceRangeOverTime(250, high, low)) return false;
   if((high - low) < g_min_volatility_threshold) return false;

   return true;
}

//+------------------------------------------------------------------+
//| NODE 3: Microstructure Analysis                                  |
//+------------------------------------------------------------------+
void AnalyzeMicrostructure()
{
   ulong time_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].time_msc;
   double price_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].last;
   double price_then = 0;
   if(!GetPriceAtTime(time_now - 150, price_then)) return;
   
   double price_thrust = MathAbs(price_now - price_then);
   int tick_velocity = GetTickCountOverTime(300);

   if(price_thrust > g_price_spike_threshold)
   {
      if(tick_velocity < LowParticipationThreshold) HandleMeanReversionLogic();
      else if(tick_velocity > HighParticipationThreshold) HandleMomentumLogic();
   }
}

//+------------------------------------------------------------------+
//| NODE 4A: Mean Reversion Logic                                    |
//+------------------------------------------------------------------+
void HandleMeanReversionLogic()
{
   ulong time_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].time_msc;
   double price_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].last;
   double price_then = 0;
   if(!GetPriceAtTime(time_now - 100, price_then)) return;

   double price_change_pips = MathAbs(price_now - price_then) / g_point_value / 10;
   
   if(price_change_pips > 0.3)
   {
      ENUM_ORDER_TYPE order_type = (price_now > price_then) ? ORDER_TYPE_SELL_LIMIT : ORDER_TYPE_BUY_LIMIT;
      ExecuteTrade(order_type);
   }
}

//+------------------------------------------------------------------+
//| NODE 4B: Momentum Logic                                          |
//+------------------------------------------------------------------+
void HandleMomentumLogic()
{
    double price_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].last;
    double price_then = 0;
    if(!GetPriceAtTime(g_tick_history[(g_tick_counter-1) & BUFFER_MASK].time_msc - 150, price_then)) return;

    ENUM_ORDER_TYPE trade_direction = (price_now > price_then) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
    ExecuteTrade(trade_direction);
}

//+------------------------------------------------------------------+
//| NODE 5: Execution Module                                         |
//+------------------------------------------------------------------+
void ExecuteTrade(ENUM_ORDER_TYPE order_type)
{
   if(PositionsTotal() >= MaxOpenTradeCount) return;

   MqlTradeRequest request={};
   request.action = (order_type == ORDER_TYPE_BUY_LIMIT || order_type == ORDER_TYPE_SELL_LIMIT) ? TRADE_ACTION_PENDING : TRADE_ACTION_DEAL;
   request.symbol = g_symbol;
   request.magic  = MagicNumber;
   request.type_filling = ORDER_FILLING_IOC;
   request.deviation = 5;
   
   double lots = NormalizeDouble((AccountInfoDouble(ACCOUNT_EQUITY) * (LotSizePercent/100.0)) / 100000, 2);
   if(lots < SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN)) lots = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN);
   request.volume = lots;
   
   double ask = SymbolInfoDouble(g_symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(g_symbol, SYMBOL_BID);
   double high_500ms = 0, low_500ms = 0;
   if(!GetPriceRangeOverTime(500, high_500ms, low_500ms)) return;
   
   double spread_in_ticks = (ask-bid) / g_point_value;
   double volatility_in_ticks = (high_500ms-low_500ms) / g_point_value;
   int digits = (int)SymbolInfoInteger(g_symbol, SYMBOL_DIGITS);

   if(order_type == ORDER_TYPE_BUY || order_type == ORDER_TYPE_BUY_LIMIT)
   {
      request.type = (request.action == TRADE_ACTION_DEAL) ? ORDER_TYPE_BUY : ORDER_TYPE_BUY_LIMIT;
      request.price = (request.action == TRADE_ACTION_DEAL) ? ask : ask - g_point_value;
      
      double stop_loss_ticks = BaseSLPips*10 + (spread_in_ticks * 1.5) + volatility_in_ticks;
      double take_profit_ticks = BaseTPPips*10 + (spread_in_ticks * 0.5);
      
      request.sl = NormalizeDouble(request.price - (stop_loss_ticks * g_point_value), digits);
      request.tp = NormalizeDouble(request.price + (take_profit_ticks * g_point_value), digits);
   }
   else if(order_type == ORDER_TYPE_SELL || order_type == ORDER_TYPE_SELL_LIMIT)
   {
      request.type = (request.action == TRADE_ACTION_DEAL) ? ORDER_TYPE_SELL : ORDER_TYPE_SELL_LIMIT;
      request.price = (request.action == TRADE_ACTION_DEAL) ? bid : bid + g_point_value;
      
      double stop_loss_ticks = BaseSLPips*10 + (spread_in_ticks * 1.5) + volatility_in_ticks;
      double take_profit_ticks = BaseTPPips*10 + (spread_in_ticks * 0.5);
      
      request.sl = NormalizeDouble(request.price + (stop_loss_ticks * g_point_value), digits);
      request.tp = NormalizeDouble(request.price - (take_profit_ticks * g_point_value), digits);
   }

   MqlTradeResult result={};
   if(!OrderSendAsync(request,result))
   {
      Print("OrderSendAsync failed! Error code: ", GetLastError());
   }
}

//+------------------------------------------------------------------+
//| Helper Functions for Data Analysis                               |
//+------------------------------------------------------------------+
bool GetPriceAtTime(ulong target_time_msc, out double &price)
{
   for(ulong i = 1; i < BUFFER_SIZE; i++)
   {
      if(i >= g_tick_counter) break; 
      ulong index = (g_tick_counter - i) & BUFFER_MASK;
      if(g_tick_history[index].time_msc <= target_time_msc)
      {
         price = g_tick_history[index].last;
         return true;
      }
   }
   return false;
}

int GetTickCountOverTime(ulong time_range_msc)
{
   int count = 0;
   ulong time_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].time_msc;
   ulong time_cutoff = time_now - time_range_msc;
   
   for(ulong i = 1; i < BUFFER_SIZE; i++)
   {
      if(i >= g_tick_counter) break; 
      ulong index = (g_tick_counter - i) & BUFFER_MASK;
      if(g_tick_history[index].time_msc >= time_cutoff) count++;
      else break;
   }
   return count;
}

bool GetPriceRangeOverTime(ulong time_range_msc, out double &high, out double &low)
{
    high = 0;
    low = DBL_MAX;
    bool found = false;
    ulong time_now = g_tick_history[(g_tick_counter - 1) & BUFFER_MASK].time_msc;
    ulong time_cutoff = time_now - time_range_msc;
    
    for(ulong i = 1; i < BUFFER_SIZE; i++)
    {
        if(i >= g_tick_counter) break;
        ulong index = (g_tick_counter - i) & BUFFER_MASK;
        
        if(g_tick_history[index].time_msc >= time_cutoff && g_tick_history[index].time_msc > 0)
        {
            found = true;
            double price_from_buffer = g_tick_history[index].last;
            if(price_from_buffer > high) high = price_from_buffer;
            if(price_from_buffer < low) low = price_from_buffer;
        }
        else if(g_tick_history[index].time_msc < time_cutoff)
        {
            break;
        }
    }
    return found;
}
//+------------------------------------------------------------------+