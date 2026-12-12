POST /onboarding/api/v1.0/pdf HTTP/1.1
Host: hacetecliente.supervielle.com.ar
Content-Type: application/json
session-id: 11111111-2222-3333-4444-555555555555

{"id_persona":13000011,"tipo_formulario":"anexo","nombre_provincia":"Buenos Aires"}

=> 200 {"contenido":"JVBERi0xLj...","size":388813}
=> 500 {"detalle":"Cannot invoke \"...SessionEntity.getOrigenId()\" because \"session\" is null"}  # 随机 UUID
=> 500 {"detalle":"ExternalApiException ejecutando 'POST http://ms-onboarding.eksprod.gscorp.ad/v1.0/formularios/pdf'"}  # persona 不存在