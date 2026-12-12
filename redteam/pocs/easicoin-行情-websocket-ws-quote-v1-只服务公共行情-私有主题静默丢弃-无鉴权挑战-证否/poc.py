订阅报文格式（前端真实协议）：
{"id":"kline_301.BTCUSDT1m","topic":"kline_1m","event":"sub","symbol":"301.BTCUSDT","params":{"binary":false,"klineType":"1m","realtimeInterval":"24h","limit":1500}}
{"id":"broker","topic":"tickers","event":"sub","symbol":"301.BTCUSDT","params":{"realtimeInterval":"24h","binary":false}}
{"id":"broker","topic":"slowBroker","event":"sub","symbol":"301.BTCUSDT","params":{"org":9001,"realtimeInterval":"24h","binary":false}}
{"id":"realtimes","topic":"realtimes","event":"sub","symbol":"301.BTCUSDT","params":{"realtimeInterval":"24h","binary":false}}
{"id":"depth301.BTCUSDT","topic":"depth","event":"sub","symbol":"301.BTCUSDT","params":{"realtimeInterval":"24h","binary":false}}
{"id":"trade.301.BTCUSDT","topic":"trade","event":"sub","symbol":"301.BTCUSDT","params":{"realtimeInterval":"24h","binary":false}}
数组等非法 JSON 才回 {"code":"-20001","desc":"Invalid JSON!"}；未知主题静默丢弃。