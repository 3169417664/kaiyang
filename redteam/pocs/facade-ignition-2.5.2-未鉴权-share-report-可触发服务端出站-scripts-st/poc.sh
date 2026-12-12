facade/ignition 2.5.2 —— src/IgnitionServiceProvider.php:149-163 路由组

group(['prefix' => '_ignition', 'middleware' => [IgnitionEnabled::class]])
  GET  health-check                 => HealthCheckController
  POST execute-solution             => ExecuteSolutionController   + IgnitionConfigValueEnabled:enableRunnableSolutions
  POST share-report                 => ShareReportController       + IgnitionConfigValueEnabled:enableShareButton
  GET  scripts/{script}             => ScriptController            （无额外开关）
  GET  styles/{style}               => StyleController             （无额外开关）

关键源码：
- IgnitionConfig.php:44  enable_share_button 默认 true
- IgnitionConfig.php:49-52 enable_runnable_solutions 默认 = config('app.debug')
- ScriptController.php:12-18  response(file_get_contents(Ignition::scripts()[$request->script]), 200, ['Content-Type'=>'application/javascript'])
- Ignition.php:30-37          scripts() = collect(static::$tabs)->flatMap(fn($tab)=>$tab->scripts)->unique()->toArray()
  ⇒ request->script 只是数组 KEY，不是文件路径；默认 tabs 无 scripts 注册 ⇒ 任意 key 都 Undefined index → 500。**不是 LFI。**
- ShareReportController.php:14  handle(json_decode($request->get('report'), true), $request->get('tabs'), $request->get('lineSelection'))
- ShareReportRequest.php:12-13  'report'=>'required', 'tabs'=>'required|array|min:1'   （不校验 report 的类型）
- ShareReportAction.php:31-39   try { return $this->client->post('public-reports', [...]) } catch (Exception $e) { throw new UnableToShareErrorException($e->getMessage()); }

⇒ report 必须是「字符串化 JSON」（json_decode 需要 string）；传 JSON 对象会在 :14 抛
   "json_decode() expects parameter 1 to be string, array given" 而停在控制器入口。
⇒ 出站目标 = flare-client 静态 base_uri + 静态 api_token，请求侧不可控 ⇒ 非 SSRF；
   可主张的是「匿名可驱动出站 + 报告内容可控 + 无频率限制」。