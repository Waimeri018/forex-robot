//+------------------------------------------------------------------+
//|                                              ProfitPilotV16.mq5  |
//|                                  Copyright 2026, Profit Pilot EA |
//|                                       https://www.mql5.com       |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Profit Pilot EA"
#property link      "https://www.mql5.com"
#property version   "16.20"
#property strict
#property description "PROFIT PILOT V16 - Momentum scalping EA"
#property description "Uses server-side protection and account-mode-safe reversals."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\SymbolInfo.mqh>
#include <Trade\AccountInfo.mqh>

enum ENUM_LOT_MODE
  {
   LOT_MODE_FIXED = 0,
   LOT_MODE_RISK  = 1
  };

enum ENUM_TIMEFRAME_SELECTION
  {
   TF_CURRENT = 0,
   TF_M1      = 1,
   TF_M5      = 5
  };

enum ENUM_EA_STATE
  {
   STATE_IDLE                 = 0,
   STATE_ANALYZING            = 1,
   STATE_BULLISH_SETUP        = 2,
   STATE_BULLISH_ACTIVE       = 3,
   STATE_BULLISH_TRAILING     = 4,
   STATE_REVERSAL_TO_BEARISH  = 5,
   STATE_BEARISH_SETUP        = 6,
   STATE_BEARISH_ACTIVE       = 7,
   STATE_BEARISH_TRAILING     = 8,
   STATE_REVERSAL_TO_BULLISH  = 9,
   STATE_EXIT                 = 10,
   STATE_COOLDOWN             = 11
  };

input string                    InpEAName               = "PROFIT PILOT V16";
input ulong                     InpMagicNumber          = 161616;
input ENUM_TIMEFRAME_SELECTION  InpTradingTimeframe     = TF_CURRENT;
input bool                      InpUseHTFFilter         = true;
input ENUM_LOT_MODE             InpLotMode              = LOT_MODE_FIXED;
input double                    InpFixedLotSize         = 0.01;
input double                    InpRiskPercent          = 1.0;
input double                    InpMaxLotSize           = 10.0;
input int                       InpInitialStopDistance  = 25;
input int                       InpMinStopDistance      = 20;
input int                       InpMaxStopDistance      = 30;
input int                       InpMinModDistance       = 3;
input int                       InpTrailingDistance     = 25;
input int                       InpTrailingStep         = 3;
input bool                      InpUseTakeProfit        = false;
input int                       InpTakeProfitPoints     = 100;
input bool                      InpUseBreakEven         = true;
input int                       InpBreakEvenTrigger     = 15;
input int                       InpProfitLockDistance   = 3;
input int                       InpFastEMA              = 8;
input int                       InpSlowEMA              = 21;
input int                       InpRSIPeriod            = 14;
input double                    InpRSIBullishThreshold  = 52.0;
input double                    InpRSIBearishThreshold  = 48.0;
input int                       InpATRPeriod            = 14;
input double                    InpMinATRPoints         = 5.0;
input int                       InpMaxSpreadPoints      = 25;
input double                    InpMaxDailyLossAccount  = 100.0;
input double                    InpMaxEquityDrawdownPct = 10.0;
input int                       InpCooldownSeconds      = 15;
input bool                      InpUseSessionFilter     = false;
input string                    InpSessionStart         = "08:00";
input string                    InpSessionEnd           = "20:00";
input bool                      InpEnableBuy            = true;
input bool                      InpEnableSell           = true;
input bool                      InpEnableReversalSystem = true;
input string                    InpBridgeURL            = "";                  // HTTPS bridge endpoint, blank disables telemetry
input string                    InpBridgeToken          = "";                  // Shared secret; configure privately in MT5
input int                       InpBridgePublishSeconds = 5;                   // Telemetry interval (seconds)

CTrade        m_trade;
CPositionInfo m_position;
CSymbolInfo   m_symbol;
CAccountInfo  m_account;

int            m_handleFastEMA    = INVALID_HANDLE;
int            m_handleSlowEMA    = INVALID_HANDLE;
int            m_handleHTFFastEMA = INVALID_HANDLE;
int            m_handleHTFSlowEMA = INVALID_HANDLE;
int            m_handleRSI        = INVALID_HANDLE;
int            m_handleATR        = INVALID_HANDLE;
ENUM_TIMEFRAMES m_tradingTF       = PERIOD_M1;
ENUM_EA_STATE   m_currentState    = STATE_ANALYZING;
datetime        m_lastCooldownTime= 0;
datetime        m_dayStartTime    = 0;
datetime        m_lastSignalBar   = 0;
double          m_startingDailyEquity = 0.0;
double          m_peakEquity          = 0.0;
int             m_pendingReverse      = 0;
datetime        m_pendingReverseTime  = 0;
datetime        m_nextReverseAttempt  = 0;
datetime        m_lastBridgeLogTime   = 0;
int             m_lastBridgeErrorCode = 0;
string          m_storagePrefix;
string          m_reversalPrefix;

int OnInit()
  {
   if(!ValidateInputs())
      return INIT_PARAMETERS_INCORRECT;

   if(!m_symbol.Name(_Symbol) || !m_symbol.Refresh())
     {
      Print("[ERROR] Failed to initialize symbol parameters for ", _Symbol);
      return INIT_FAILED;
     }

   switch(InpTradingTimeframe)
     {
      case TF_M1: m_tradingTF = PERIOD_M1; break;
      case TF_M5: m_tradingTF = PERIOD_M5; break;
      default:    m_tradingTF = (ENUM_TIMEFRAMES)_Period; break;
     }

   m_trade.SetExpertMagicNumber(InpMagicNumber);
   m_trade.SetMarginMode();
   m_trade.SetTypeFillingBySymbol(_Symbol);
   m_trade.SetAsyncMode(false);

   m_handleFastEMA = iMA(_Symbol, m_tradingTF, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
   m_handleSlowEMA = iMA(_Symbol, m_tradingTF, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   m_handleRSI     = iRSI(_Symbol, m_tradingTF, InpRSIPeriod, PRICE_CLOSE);
   m_handleATR     = iATR(_Symbol, m_tradingTF, InpATRPeriod);

   if(InpUseHTFFilter)
     {
      ENUM_TIMEFRAMES htf = (m_tradingTF == PERIOD_M1) ? PERIOD_M5 : PERIOD_M15;
      m_handleHTFFastEMA = iMA(_Symbol, htf, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
      m_handleHTFSlowEMA = iMA(_Symbol, htf, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
     }

   if(m_handleFastEMA == INVALID_HANDLE || m_handleSlowEMA == INVALID_HANDLE ||
      m_handleRSI == INVALID_HANDLE || m_handleATR == INVALID_HANDLE ||
      (InpUseHTFFilter && (m_handleHTFFastEMA == INVALID_HANDLE ||
                           m_handleHTFSlowEMA == INVALID_HANDLE)))
     {
      Print("[ERROR] Failed to create one or more indicator handles.");
      ReleaseIndicators();
      return INIT_FAILED;
     }

   m_storagePrefix = BuildStoragePrefix();
   m_reversalPrefix = BuildReversalPrefix();
   InitializeRiskTracking();
   RestorePendingReversal();
   ReconstructEAState();
   if(StringLen(InpBridgeURL) > 0)
     {
      if(!EventSetTimer(InpBridgePublishSeconds))
        {
         Print("[ERROR] Failed to start the MT5 telemetry timer. Error: ", GetLastError());
         ReleaseIndicators();
         return INIT_FAILED;
        }
      Print("[BRIDGE] Telemetry publishing enabled. Add the bridge origin to MT5 WebRequest allowlist.");
     }
   Print("[INIT] ", InpEAName, " initialized on ", _Symbol, " ",
         EnumToString(m_tradingTF), ". State: ", EnumToString(m_currentState));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ReleaseIndicators();
   ObjectsDeleteAll(0, "PPV16_");
   Comment("");
  }

void OnTimer()
  {
   if(StringLen(InpBridgeURL) > 0)
     {
      if(m_symbol.RefreshRates())
        {
         UpdateRiskTracking();
         ReconstructEAState();
         PublishBridgeStatus();
        }
     }
  }

void OnTick()
  {
   if(!m_symbol.RefreshRates())
      return;

   UpdateRiskTracking();
   UpdateDashboard();
   ReconstructEAState();

   // Existing positions continue to be protected even while new entries are halted.
   ManageOpenPositions();

   if(IsRiskLimitExceeded())
     {
      m_pendingReverse = 0;
      StorePendingReversal();
      return;
     }

   if(GetActivePositionCount() > 0)
      return;

   if(m_pendingReverse != 0)
     {
      ProcessPendingReversal();
      return;
     }

   if(TimeCurrent() - m_lastCooldownTime < InpCooldownSeconds)
      return;

   if(!CheckTradingAllowed())
      return;

   datetime barTime = iTime(_Symbol, m_tradingTF, 0);
   if(barTime == 0 || barTime == m_lastSignalBar)
      return;
   m_lastSignalBar = barTime;

   int direction = EvaluateMarketDirection();
   if(direction > 0 && InpEnableBuy)
      ExecuteEntry(ORDER_TYPE_BUY);
   else if(direction < 0 && InpEnableSell)
      ExecuteEntry(ORDER_TYPE_SELL);
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(!InpEnableReversalSystem || trans.type != TRADE_TRANSACTION_DEAL_ADD ||
      trans.deal == 0 || !HistoryDealSelect(trans.deal))
      return;

   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagicNumber ||
      HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol ||
      (ENUM_DEAL_REASON)HistoryDealGetInteger(trans.deal, DEAL_REASON) != DEAL_REASON_SL)
      return;

   ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY)
      return;

   ENUM_DEAL_TYPE dealType = (ENUM_DEAL_TYPE)HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   if(dealType != DEAL_TYPE_BUY && dealType != DEAL_TYPE_SELL)
      return;

   m_pendingReverse = (dealType == DEAL_TYPE_BUY) ? 1 : -1;
   m_pendingReverseTime = TimeCurrent();
   m_nextReverseAttempt = m_pendingReverseTime + InpCooldownSeconds;
   m_lastCooldownTime = m_pendingReverseTime;
   StorePendingReversal();
   m_currentState = (m_pendingReverse > 0) ? STATE_REVERSAL_TO_BULLISH : STATE_REVERSAL_TO_BEARISH;
   Print("[REVERSAL] Stop-loss exit detected. Queued ",
         (m_pendingReverse > 0 ? "BUY" : "SELL"), " after cooldown and safety checks.");
  }

bool ValidateInputs()
  {
   if(InpFastEMA <= 0 || InpSlowEMA <= InpFastEMA || InpRSIPeriod <= 0 || InpATRPeriod <= 0)
     {
      Print("[ERROR] EMA/RSI/ATR periods are invalid.");
      return false;
     }
   if(InpInitialStopDistance <= 0 || InpMinStopDistance <= 0 ||
      InpMaxStopDistance < InpMinStopDistance || InpTrailingDistance <= 0 ||
      InpTrailingStep <= 0 || InpMinModDistance < 0)
     {
      Print("[ERROR] Stop and trailing distances are invalid.");
      return false;
     }
   if(InpLotMode == LOT_MODE_FIXED && InpFixedLotSize <= 0)
     {
      Print("[ERROR] Fixed lot size must be greater than zero.");
      return false;
     }
   if(InpLotMode == LOT_MODE_RISK && (InpRiskPercent <= 0 || InpRiskPercent > 100))
     {
      Print("[ERROR] Risk percentage must be greater than zero and at most 100.");
      return false;
     }
   if(InpMaxLotSize <= 0 || InpMaxSpreadPoints < 0 ||
      InpCooldownSeconds < 0 || InpTakeProfitPoints <= 0 ||
      InpBridgePublishSeconds < 2 || InpBridgePublishSeconds > 60 ||
      InpBreakEvenTrigger < 0 || InpProfitLockDistance < 0 ||
      InpMinATRPoints < 0 || InpMaxDailyLossAccount < 0 ||
      InpMaxEquityDrawdownPct < 0 || InpMaxEquityDrawdownPct > 100 ||
      InpRSIBullishThreshold < 0 || InpRSIBullishThreshold > 100 ||
      InpRSIBearishThreshold < 0 || InpRSIBearishThreshold > 100)
     {
      Print("[ERROR] One or more risk, trade, or filter inputs are invalid.");
      return false;
     }
   if(StringLen(InpBridgeURL) > 0 &&
      !IsValidBridgeToken())
     {
      Print("[ERROR] Bridge token must be 32-128 URL-safe characters when telemetry is enabled.");
      return false;
     }
   if(StringLen(InpBridgeURL) > 0 &&
      StringFind(InpBridgeURL, "https://") != 0 &&
      StringFind(InpBridgeURL, "http://127.0.0.1:8787") != 0 &&
      StringFind(InpBridgeURL, "http://localhost:8787") != 0)
     {
      Print("[ERROR] Use an HTTPS bridge URL. HTTP is allowed only for local development.");
      return false;
     }
   if(InpUseSessionFilter &&
      (!IsValidTimeString(InpSessionStart) || !IsValidTimeString(InpSessionEnd)))
     {
      Print("[ERROR] Session times must use HH:MM format.");
      return false;
     }
   return true;
  }

bool IsValidBridgeToken()
  {
   int length = StringLen(InpBridgeToken);
   if(length < 32 || length > 128)
      return false;
   for(int i = 0; i < length; i++)
     {
      ushort character = StringGetCharacter(InpBridgeToken, i);
      bool valid = (character >= 48 && character <= 57) ||
                   (character >= 65 && character <= 90) ||
                   (character >= 97 && character <= 122) ||
                   character == 45 || character == 95;
      if(!valid)
         return false;
     }
   return true;
  }

bool IsValidTimeString(const string value)
  {
   if(StringLen(value) != 5 || StringSubstr(value, 2, 1) != ":")
      return false;
   for(int i = 0; i < 5; i++)
     {
      if(i == 2)
         continue;
      ushort character = StringGetCharacter(value, i);
      if(character < 48 || character > 57)
         return false;
     }
   int hour = (int)StringToInteger(StringSubstr(value, 0, 2));
   int minute = (int)StringToInteger(StringSubstr(value, 3, 2));
   return hour <= 23 && minute <= 59;
  }

void ExecuteEntry(const ENUM_ORDER_TYPE orderType)
  {
   if(GetActivePositionCount() > 0 || !CheckTradingAllowed())
      return;
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING &&
      HasAnySymbolPosition())
     {
      Print("[SAFETY] Entry skipped: a position already exists on this symbol in netting mode.");
      return;
     }

   double point = m_symbol.Point();
   double entryPrice = (orderType == ORDER_TYPE_BUY) ? m_symbol.Ask() : m_symbol.Bid();
   double distance = CalculateValidStopDistance();
   double stopLoss = (orderType == ORDER_TYPE_BUY)
                     ? NormalizePriceDown(entryPrice - distance * point)
                     : NormalizePriceUp(entryPrice + distance * point);
   double takeProfit = 0.0;
   if(InpUseTakeProfit)
     {
      double tpMinimum = BrokerMinimumDistance() + 2.0;
      if(orderType == ORDER_TYPE_BUY)
         tpMinimum += m_symbol.Spread();
      double tpDistance = MathMax(InpTakeProfitPoints, tpMinimum);
      takeProfit = (orderType == ORDER_TYPE_BUY)
                   ? NormalizePriceUp(entryPrice + tpDistance * point)
                   : NormalizePriceDown(entryPrice - tpDistance * point);
     }

   double lots = CalculateLotSize(orderType, entryPrice, stopLoss);
   if(lots <= 0.0)
      return;

   bool sent = (orderType == ORDER_TYPE_BUY)
               ? m_trade.Buy(lots, _Symbol, 0.0, stopLoss, takeProfit, "PPV16 Buy")
               : m_trade.Sell(lots, _Symbol, 0.0, stopLoss, takeProfit, "PPV16 Sell");
   if(!sent || !IsTradeResultSuccessful())
     {
      Print("[ERROR] ", EnumToString(orderType), " entry failed: ",
            m_trade.ResultRetcodeDescription(), " (", m_trade.ResultRetcode(), ")");
      return;
     }

   m_currentState = (orderType == ORDER_TYPE_BUY) ? STATE_BULLISH_ACTIVE : STATE_BEARISH_ACTIVE;
   Print("[ENTRY] ", EnumToString(orderType), " opened. Volume: ", DoubleToString(lots, 8),
         ", SL: ", DoubleToString(stopLoss, m_symbol.Digits()));
  }

void ManageOpenPositions()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_position.SelectByIndex(i) || m_position.Symbol() != _Symbol ||
         m_position.Magic() != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE type = m_position.PositionType();
      double openPrice = m_position.PriceOpen();
      double currentSL = m_position.StopLoss();
      double currentTP = m_position.TakeProfit();
      double point = m_symbol.Point();
      double desiredSL = currentSL;

      if(type == POSITION_TYPE_BUY)
        {
         double bid = m_symbol.Bid();
         if(desiredSL == 0.0)
            desiredSL = openPrice - CalculateValidStopDistance() * point;
         if(InpUseBreakEven && bid - openPrice >= InpBreakEvenTrigger * point)
            desiredSL = MathMax(desiredSL, openPrice + InpProfitLockDistance * point);
         if(bid - openPrice >= InpTrailingDistance * point)
           {
            double trailSL = bid - InpTrailingDistance * point;
            if(currentSL == 0.0 || trailSL - currentSL >= InpTrailingStep * point)
               desiredSL = MathMax(desiredSL, trailSL);
           }

         double maxAllowedSL = bid - (BrokerMinimumDistance() + 2.0) * point;
         if(desiredSL > maxAllowedSL)
            desiredSL = maxAllowedSL;
         if(desiredSL > 0.0 && (currentSL == 0.0 ||
                               desiredSL - currentSL >= MathMax(InpMinModDistance, 1) * point))
            ModifyPosition(m_position.Ticket(), NormalizePriceDown(desiredSL), currentTP);
         m_currentState = (currentSL > 0.0 && currentSL >= openPrice)
                          ? STATE_BULLISH_TRAILING : STATE_BULLISH_ACTIVE;
        }
      else if(type == POSITION_TYPE_SELL)
        {
         double ask = m_symbol.Ask();
         if(desiredSL == 0.0)
            desiredSL = openPrice + CalculateValidStopDistance() * point;
         if(InpUseBreakEven && openPrice - ask >= InpBreakEvenTrigger * point)
           {
            double lockSL = openPrice - InpProfitLockDistance * point;
            desiredSL = MathMin(desiredSL, lockSL);
           }
         if(openPrice - ask >= InpTrailingDistance * point)
           {
            double trailSL = ask + InpTrailingDistance * point;
            if(currentSL == 0.0 || currentSL - trailSL >= InpTrailingStep * point)
               desiredSL = MathMin(desiredSL, trailSL);
           }

         double minAllowedSL = ask + (BrokerMinimumDistance() + 2.0) * point;
         if(desiredSL < minAllowedSL)
            desiredSL = minAllowedSL;
         if(desiredSL > 0.0 && (currentSL == 0.0 ||
                               currentSL - desiredSL >= MathMax(InpMinModDistance, 1) * point))
            ModifyPosition(m_position.Ticket(), NormalizePriceUp(desiredSL), currentTP);
         m_currentState = (currentSL > 0.0 && currentSL <= openPrice)
                          ? STATE_BEARISH_TRAILING : STATE_BEARISH_ACTIVE;
        }
     }
  }

bool ModifyPosition(const ulong ticket, const double sl, const double tp)
  {
   if(m_trade.PositionModify(ticket, sl, tp) && IsTradeResultSuccessful())
      return true;
   Print("[WARN] Position stop modification failed for #", ticket, ": ",
         m_trade.ResultRetcodeDescription(), " (", m_trade.ResultRetcode(), ")");
   return false;
  }

void ProcessPendingReversal()
  {
   if(m_pendingReverse == 0)
      return;
   if(TimeCurrent() - m_pendingReverseTime > 86400)
     {
      Print("[REVERSAL] Queued reversal expired after 24 hours.");
      ClearPendingReversal();
      return;
     }
   if(TimeCurrent() < m_nextReverseAttempt)
      return;
   if(GetActivePositionCount() > 0 || !CheckTradingAllowed())
      return;

   if((m_pendingReverse > 0 && !InpEnableBuy) ||
      (m_pendingReverse < 0 && !InpEnableSell))
     {
      Print("[REVERSAL] Cancelled because the required trade direction is disabled.");
      ClearPendingReversal();
      return;
     }

   int direction = m_pendingReverse;
   m_nextReverseAttempt = TimeCurrent() + 5;
   ExecuteEntry((direction > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
   if(GetActivePositionCount() > 0)
      ClearPendingReversal();
  }

int EvaluateMarketDirection()
  {
   double atr[], fast[], slow[], rsi[];
   ArraySetAsSeries(atr, true);
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);
   ArraySetAsSeries(rsi, true);

   if(CopyBuffer(m_handleATR, 0, 1, 1, atr) != 1 ||
      CopyBuffer(m_handleFastEMA, 0, 1, 2, fast) != 2 ||
      CopyBuffer(m_handleSlowEMA, 0, 1, 1, slow) != 1 ||
      CopyBuffer(m_handleRSI, 0, 1, 1, rsi) != 1)
      return 0;
   if(m_symbol.Point() <= 0.0 || atr[0] / m_symbol.Point() < InpMinATRPoints)
      return 0;

   bool htfBullish = true;
   bool htfBearish = true;
   if(InpUseHTFFilter)
     {
      double htfFast[], htfSlow[];
      ArraySetAsSeries(htfFast, true);
      ArraySetAsSeries(htfSlow, true);
      if(CopyBuffer(m_handleHTFFastEMA, 0, 1, 1, htfFast) != 1 ||
         CopyBuffer(m_handleHTFSlowEMA, 0, 1, 1, htfSlow) != 1)
         return 0;
      htfBullish = htfFast[0] > htfSlow[0];
      htfBearish = htfFast[0] < htfSlow[0];
     }

   double slope = fast[0] - fast[1];
   if(fast[0] > slow[0] && slope > 0.0 &&
      rsi[0] >= InpRSIBullishThreshold && htfBullish)
      return 1;
   if(fast[0] < slow[0] && slope < 0.0 &&
      rsi[0] <= InpRSIBearishThreshold && htfBearish)
      return -1;
   return 0;
  }

double CalculateLotSize(const ENUM_ORDER_TYPE orderType,
                        const double entryPrice,
                        const double stopLoss)
  {
   double lots = InpFixedLotSize;
   if(InpLotMode == LOT_MODE_RISK)
     {
      double estimatedProfit = 0.0;
      double riskAmount = m_account.Balance() * InpRiskPercent / 100.0;
      if(!OrderCalcProfit(orderType, _Symbol, 1.0, entryPrice, stopLoss, estimatedProfit) ||
         estimatedProfit >= 0.0)
        {
         Print("[ERROR] Unable to calculate stop-loss risk for lot sizing.");
         return 0.0;
        }
      lots = riskAmount / MathAbs(estimatedProfit);
     }

   double minLot = m_symbol.LotsMin();
   double maxLot = MathMin(m_symbol.LotsMax(), InpMaxLotSize);
   double step = m_symbol.LotsStep();
   if(minLot <= 0.0 || maxLot < minLot || step <= 0.0)
     {
      Print("[ERROR] Broker lot specifications are invalid.");
      return 0.0;
     }

   lots = MathMin(lots, maxLot);
   lots = MathFloor(lots / step + 1e-8) * step;
   if(lots < minLot)
     {
      Print("[WARN] Calculated volume is below broker minimum; trade skipped to avoid exceeding configured risk.");
      return 0.0;
     }
   lots = NormalizeDouble(lots, VolumeDigits(step));

   double margin = 0.0;
   if(!OrderCalcMargin(orderType, _Symbol, lots, entryPrice, margin))
     {
      Print("[ERROR] Margin calculation failed.");
      return 0.0;
     }
   if(margin > m_account.FreeMargin())
     {
      Print("[WARN] Insufficient free margin. Required: ", margin,
            ", available: ", m_account.FreeMargin());
      return 0.0;
     }
   return lots;
  }

double CalculateValidStopDistance()
  {
   int configured = (int)MathMax(InpInitialStopDistance, InpMinStopDistance);
   configured = (int)MathMin(configured, InpMaxStopDistance);
   return MathMax(configured,
                  m_symbol.Spread() + BrokerMinimumDistance() + 2.0);
  }

double BrokerMinimumDistance()
  {
   long stops = m_symbol.StopsLevel();
   long freeze = m_symbol.FreezeLevel();
   return (double)MathMax(stops, freeze);
  }

bool HasAnySymbolPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(m_position.SelectByIndex(i) && m_position.Symbol() == _Symbol)
         return true;
   return false;
  }

double NormalizePriceDown(const double price)
  {
   double tickSize = m_symbol.TickSize();
   if(tickSize <= 0.0)
      return NormalizeDouble(price, m_symbol.Digits());
   return NormalizeDouble(MathFloor(price / tickSize + 1e-10) * tickSize,
                          m_symbol.Digits());
  }

double NormalizePriceUp(const double price)
  {
   double tickSize = m_symbol.TickSize();
   if(tickSize <= 0.0)
      return NormalizeDouble(price, m_symbol.Digits());
   return NormalizeDouble(MathCeil(price / tickSize - 1e-10) * tickSize,
                          m_symbol.Digits());
  }

int VolumeDigits(const double step)
  {
   for(int digits = 0; digits <= 8; digits++)
      if(MathAbs(step - NormalizeDouble(step, digits)) < 1e-10)
         return digits;
   return 8;
  }

bool IsTradeResultSuccessful()
  {
   uint code = m_trade.ResultRetcode();
   return (code == TRADE_RETCODE_DONE || code == TRADE_RETCODE_DONE_PARTIAL);
  }

bool CheckTradingAllowed()
  {
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ||
      !MQLInfoInteger(MQL_TRADE_ALLOWED) ||
      !AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) ||
      (int)m_symbol.Spread() > InpMaxSpreadPoints)
      return false;
   if(InpUseSessionFilter && !IsInTradingSession())
      return false;
   return true;
  }

bool IsInTradingSession()
  {
   datetime now = TimeCurrent();
   string date = TimeToString(now, TIME_DATE);
   datetime start = StringToTime(date + " " + InpSessionStart);
   datetime end = StringToTime(date + " " + InpSessionEnd);
   if(start == 0 || end == 0)
      return false;
   if(start <= end)
      return now >= start && now <= end;
   return now >= start || now <= end;
  }

bool IsRiskLimitExceeded()
  {
   double equity = m_account.Equity();
   if(InpMaxEquityDrawdownPct > 0.0 && m_peakEquity > 0.0)
     {
      double drawdown = (m_peakEquity - equity) / m_peakEquity * 100.0;
      if(drawdown >= InpMaxEquityDrawdownPct)
        {
         Print("[SAFETY] Maximum equity drawdown reached: ",
               DoubleToString(drawdown, 2), "%. New entries halted.");
         return true;
        }
     }
   double dailyPL = equity - m_startingDailyEquity;
   if(InpMaxDailyLossAccount > 0.0 && dailyPL <= -InpMaxDailyLossAccount)
     {
      Print("[SAFETY] Maximum daily loss reached: ", DoubleToString(MathAbs(dailyPL), 2),
            ". New entries halted.");
      return true;
     }
   return false;
  }

int GetActivePositionCount()
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(m_position.SelectByIndex(i) && m_position.Symbol() == _Symbol &&
         m_position.Magic() == InpMagicNumber)
         count++;
   return count;
  }

void ReconstructEAState()
  {
   bool hasBuy = false;
   bool hasSell = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_position.SelectByIndex(i) || m_position.Symbol() != _Symbol ||
         m_position.Magic() != InpMagicNumber)
         continue;
      if(m_position.PositionType() == POSITION_TYPE_BUY) hasBuy = true;
      if(m_position.PositionType() == POSITION_TYPE_SELL) hasSell = true;
     }

   if(hasBuy && !hasSell)
      m_currentState = STATE_BULLISH_ACTIVE;
   else if(hasSell && !hasBuy)
      m_currentState = STATE_BEARISH_ACTIVE;
   else if(hasBuy && hasSell)
      m_currentState = STATE_EXIT;
   else if(m_pendingReverse > 0)
      m_currentState = STATE_REVERSAL_TO_BULLISH;
   else if(m_pendingReverse < 0)
      m_currentState = STATE_REVERSAL_TO_BEARISH;
   else
      m_currentState = STATE_ANALYZING;
  }

void UpdateRiskTracking()
  {
   datetime currentDay = iTime(_Symbol, PERIOD_D1, 0);
   if(currentDay == 0)
      currentDay = (datetime)(TimeCurrent() - (TimeCurrent() % 86400));
   if(currentDay != m_dayStartTime)
     {
      m_dayStartTime = currentDay;
      m_startingDailyEquity = m_account.Equity();
      GlobalVariableSet(m_storagePrefix + ".DAY", (double)m_dayStartTime);
      GlobalVariableSet(m_storagePrefix + ".EQ", m_startingDailyEquity);
     }

   if(m_account.Equity() > m_peakEquity)
     {
      m_peakEquity = m_account.Equity();
      GlobalVariableSet(m_storagePrefix + ".PEAK", m_peakEquity);
     }
  }

void InitializeRiskTracking()
  {
   datetime currentDay = iTime(_Symbol, PERIOD_D1, 0);
   if(currentDay == 0)
      currentDay = (datetime)(TimeCurrent() - (TimeCurrent() % 86400));
   m_dayStartTime = currentDay;

   string dayKey = m_storagePrefix + ".DAY";
   string equityKey = m_storagePrefix + ".EQ";
   string peakKey = m_storagePrefix + ".PEAK";
   if(GlobalVariableCheck(dayKey) && (datetime)GlobalVariableGet(dayKey) == currentDay &&
      GlobalVariableCheck(equityKey))
      m_startingDailyEquity = GlobalVariableGet(equityKey);
   else
     {
      m_startingDailyEquity = m_account.Equity();
      GlobalVariableSet(dayKey, (double)currentDay);
      GlobalVariableSet(equityKey, m_startingDailyEquity);
     }

   m_peakEquity = GlobalVariableCheck(peakKey) ? GlobalVariableGet(peakKey) : m_account.Equity();
   if(m_account.Equity() > m_peakEquity)
      m_peakEquity = m_account.Equity();
   GlobalVariableSet(peakKey, m_peakEquity);
  }

string BuildStoragePrefix()
  {
   return StringFormat("PP16.%I64d.%I64u",
                       AccountInfoInteger(ACCOUNT_LOGIN), InpMagicNumber);
  }

string BuildReversalPrefix()
  {
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(_Symbol); i++)
     {
      hash ^= (uint)StringGetCharacter(_Symbol, i);
      hash *= 16777619;
     }
   return StringFormat("%s.%u", m_storagePrefix, hash);
  }

void RestorePendingReversal()
  {
   string dirKey = m_reversalPrefix + ".REV";
   string timeKey = m_reversalPrefix + ".RT";
   if(!InpEnableReversalSystem)
     {
      GlobalVariableDel(dirKey);
      GlobalVariableDel(timeKey);
      return;
     }
   if(!GlobalVariableCheck(dirKey) || !GlobalVariableCheck(timeKey))
      return;
   datetime savedTime = (datetime)GlobalVariableGet(timeKey);
   if(TimeCurrent() - savedTime > 86400)
     {
      GlobalVariableDel(dirKey);
      GlobalVariableDel(timeKey);
      return;
     }
   m_pendingReverse = (int)GlobalVariableGet(dirKey);
   m_pendingReverseTime = savedTime;
   m_lastCooldownTime = savedTime;
   m_nextReverseAttempt = savedTime + InpCooldownSeconds;
  }

void StorePendingReversal()
  {
   string dirKey = m_reversalPrefix + ".REV";
   string timeKey = m_reversalPrefix + ".RT";
   if(m_pendingReverse == 0)
     {
      GlobalVariableDel(dirKey);
      GlobalVariableDel(timeKey);
      return;
     }
   if(!GlobalVariableSet(dirKey, (double)m_pendingReverse) ||
      !GlobalVariableSet(timeKey, (double)m_pendingReverseTime))
      Print("[WARN] Could not persist pending reversal state.");
  }

void ClearPendingReversal()
  {
   m_pendingReverse = 0;
   m_pendingReverseTime = 0;
   m_nextReverseAttempt = 0;
   StorePendingReversal();
  }

void UpdateDashboard()
  {
   string positionText = "NONE";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_position.SelectByIndex(i) || m_position.Symbol() != _Symbol ||
         m_position.Magic() != InpMagicNumber)
         continue;
      positionText = (m_position.PositionType() == POSITION_TYPE_BUY ? "BUY " : "SELL ") +
                     DoubleToString(m_position.Volume(), VolumeDigits(m_symbol.LotsStep()));
      break;
     }

   string reversal = m_pendingReverse > 0 ? "BUY QUEUED" :
                    (m_pendingReverse < 0 ? "SELL QUEUED" : "NONE");
   string dashboard =
      "================================\n" +
      "       " + InpEAName + "\n" +
      "================================\n" +
      "Status      : " + (CheckTradingAllowed() ? "ACTIVE" : "HALTED/WAIT") + "\n" +
      "State       : " + EnumToString(m_currentState) + "\n" +
      "Position    : " + positionText + "\n" +
      "Reversal    : " + reversal + "\n" +
      "Spread      : " + IntegerToString((int)m_symbol.Spread()) + " pts\n" +
      "Initial SL  : " + DoubleToString(CalculateValidStopDistance(), 0) + " pts\n" +
      "Account Eq  : " + DoubleToString(m_account.Equity(), 2) + "\n" +
      "Daily P/L   : " + DoubleToString(m_account.Equity() - m_startingDailyEquity, 2) + "\n" +
      "================================";
   Comment(dashboard);
  }

string BridgeTimeframeLabel()
  {
   switch(m_tradingTF)
     {
      case PERIOD_M1:  return "M1";
      case PERIOD_M5:  return "M5";
      case PERIOD_M15: return "M15";
      case PERIOD_M30: return "M30";
      case PERIOD_H1:  return "H1";
      case PERIOD_H4:  return "H4";
      case PERIOD_D1:  return "D1";
      default:         return EnumToString(m_tradingTF);
     }
  }

string JsonEscape(const string value)
  {
   string escaped = "";
   for(int i = 0; i < StringLen(value); i++)
     {
      ushort character = StringGetCharacter(value, i);
      if(character == 34)
         escaped += "\\\"";
      else if(character == 92)
         escaped += "\\\\";
      else if(character == 10)
         escaped += "\\n";
      else if(character == 13)
         escaped += "\\r";
      else if(character == 9)
         escaped += "\\t";
      else if(character >= 32)
         escaped += ShortToString(character);
     }
   return escaped;
  }

string BridgePositionText()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(!m_position.SelectByIndex(i) || m_position.Symbol() != _Symbol ||
         m_position.Magic() != InpMagicNumber)
         continue;
      string side = (m_position.PositionType() == POSITION_TYPE_BUY) ? "BUY " : "SELL ";
      return side + DoubleToString(m_position.Volume(), VolumeDigits(m_symbol.LotsStep()));
     }
   return "NONE";
  }

string BuildBridgeStatusPayload()
  {
   string state = EnumToString(m_currentState);
   if(StringFind(state, "STATE_") == 0)
      state = StringSubstr(state, 6);

   string reversal = (m_pendingReverse > 0) ? "BUY" :
                     ((m_pendingReverse < 0) ? "SELL" : "NONE");
   string riskMode = (InpLotMode == LOT_MODE_RISK) ? "Risk" : "Fixed";
   bool tradingAllowed = CheckTradingAllowed() && !IsRiskLimitExceeded();

   string payload =
      "{\"schemaVersion\":1" +
      ",\"eaName\":\"" + JsonEscape(InpEAName) + "\"" +
      ",\"symbol\":\"" + JsonEscape(_Symbol) + "\"" +
      ",\"timeframe\":\"" + BridgeTimeframeLabel() + "\"" +
      ",\"state\":\"" + JsonEscape(state) + "\"" +
      ",\"position\":\"" + JsonEscape(BridgePositionText()) + "\"" +
      ",\"reversal\":\"" + reversal + "\"" +
      ",\"currency\":\"" + JsonEscape(m_account.Currency()) + "\"" +
      ",\"equity\":" + DoubleToString(m_account.Equity(), 2) +
      ",\"dailyPL\":" + DoubleToString(m_account.Equity() - m_startingDailyEquity, 2) +
      ",\"spread\":" + DoubleToString(m_symbol.Spread(), 1) +
      ",\"protectionPoints\":" + DoubleToString(CalculateValidStopDistance(), 1) +
      ",\"tradingAllowed\":" + (tradingAllowed ? "true" : "false") +
      ",\"parameters\":{" +
      "\"riskMode\":\"" + riskMode + "\"" +
      ",\"fixedLot\":" + DoubleToString(InpFixedLotSize, 8) +
      ",\"buyEnabled\":" + (InpEnableBuy ? "true" : "false") +
      ",\"sellEnabled\":" + (InpEnableSell ? "true" : "false") +
      ",\"reversalEnabled\":" + (InpEnableReversalSystem ? "true" : "false") +
      ",\"breakEven\":" + (InpUseBreakEven ? "true" : "false") +
      ",\"takeProfit\":" + (InpUseTakeProfit ? "true" : "false") +
      "}}";
   return payload;
  }

void PublishBridgeStatus()
  {
   string payload = BuildBridgeStatusPayload();
   char requestData[];
   int dataLength = StringToCharArray(payload, requestData, 0, WHOLE_ARRAY, CP_UTF8);
   if(dataLength <= 1)
      return;
   ArrayResize(requestData, dataLength - 1);

   char responseData[];
   string responseHeaders;
   string headers = "Content-Type: application/json\r\nAuthorization: Bearer " +
                    InpBridgeToken + "\r\n";
   ResetLastError();
   int statusCode = WebRequest("POST", InpBridgeURL, headers, 3000,
                               requestData, responseData, responseHeaders);
   int errorCode = GetLastError();
   if(statusCode >= 200 && statusCode < 300)
     {
      m_lastBridgeErrorCode = 0;
      return;
     }

   if(statusCode < 0)
      statusCode = -errorCode;
   datetime now = TimeCurrent();
   if(statusCode != m_lastBridgeErrorCode || now - m_lastBridgeLogTime >= 60)
     {
      Print("[BRIDGE] Telemetry publish failed. Code: ", statusCode,
            ". Check the URL, token, network, and MT5 WebRequest allowlist.");
      m_lastBridgeErrorCode = statusCode;
      m_lastBridgeLogTime = now;
     }
  }

void ReleaseIndicators()
  {
   if(m_handleFastEMA != INVALID_HANDLE) IndicatorRelease(m_handleFastEMA);
   if(m_handleSlowEMA != INVALID_HANDLE) IndicatorRelease(m_handleSlowEMA);
   if(m_handleRSI != INVALID_HANDLE) IndicatorRelease(m_handleRSI);
   if(m_handleATR != INVALID_HANDLE) IndicatorRelease(m_handleATR);
   if(m_handleHTFFastEMA != INVALID_HANDLE) IndicatorRelease(m_handleHTFFastEMA);
   if(m_handleHTFSlowEMA != INVALID_HANDLE) IndicatorRelease(m_handleHTFSlowEMA);
  }
//+------------------------------------------------------------------+
