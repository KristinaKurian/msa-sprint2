- Helm разворачивает две версии одного stateless сервиса: v1 (feature=false)
  и v2 (feature=true), каждая в отдельном Deployment, с общей ClusterIP
  Service. В namespace default включается sidecar injection Istio; pod
  содержит приложение и Envoy.
- Gateway принимает запросы на booking-service.default.svc.cluster.local.
  Canary VirtualService распределяет трафик 90% на primary pool с
  приоритетом v1, 10% непосредственно на v2.
- Для fallback primary pool содержит обе версии; DestinationRule
  задаёт failoverPriority ["version=v1"]. При исключении/отсутствии v1
  запросы обслуживаются v2. Outlier detection исключает endpoint после
  5xx, а retryRemoteLocalities и retryIgnorePreviousHosts позволяют
  повторить запрос на резервной версии.
- Circuit Breaking задаётся через DestinationRule: maxConnections=100,
  http1MaxPendingRequests=50, http2MaxRequests=100, maxRetries=10 и
  outlierDetection. Retry задаётся в VirtualService: до трёх повторов
  при 5xx, connect-failure, reset, refused-stream, perTryTimeout=2s,
  общий timeout=10s. В DestinationRule нет поля HTTP retries.
- EnvoyFilter с Lua читает X-Feature-Enabled, вычисляет защищённый от прямой
  подстановки внутренний route header и очищает route cache. Первый
  маршрут VirtualService отправляет запросы с этим признаком на v2.
  Без feature header сохраняется вероятностный canary 90/10.