#!/usr/bin/env bash
# OBE 企业网银 agenda /destinatarios 零鉴权写面验证（新增 → 回读 → 删除 → 复原）
# 用法: OBE_HOST=empresas.example.com CBU=0070999888000098765432 CUIL=27999999992 ./obe_agenda_unauth_write.sh
# 硬性要求: 禁止走代理（否则假 200/假 422）、请求间隔 >=3.3s、只用合成数据、结束必须清理
set -u
OBE_HOST="${OBE_HOST:?need OBE_HOST}"
CBU="${CBU:-0070999888000098765432}"
CUIL="${CUIL:-27999999992}"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
BASE="https://$OBE_HOST/obe/modulos/agenda/api/v1.0"

echo "[0] baseline GET (no cookie, no authorization)"
curl -sS --noproxy '*' -D base.hdr -H "User-Agent: $UA" "$BASE/agenda" -o base.json
echo "    bytes=$(wc -c < base.json) sha256=$(sha256sum base.json | cut -c1-16)"
sleep 3.5

echo "[1] anonymous POST synthetic destinatario"
curl -sS --noproxy '*' -D post.hdr -X POST -H "User-Agent: $UA" -H 'Content-Type: application/json' \
  "$BASE/destinatarios" -o post.json --data "{
  \"nombre\":\"ZZ-SYNTH2-849705\",
  \"numeroDocumento\":\"$CUIL\",
  \"cbuCvu\":\"$CBU\",
  \"alias\":\"zzq2849705\",
  \"nombreBanco\":\"Galicia\",
  \"tipoCuenta\":\"CA\",
  \"correo\":\"zzq2849705@example.com\",
  \"descripcion\":\"ZZ-SYNTH2\",
  \"moneda\":2}"
echo "    -> $(head -1 post.hdr | tr -d '\r')  body=$(cat post.json)"
# 判据: 200 + {"message":"Se agendó el destinatario."}
sleep 3.5

echo "[2] read-back: entry must be persisted (server side id + timestamp)"
curl -sS --noproxy '*' -H "User-Agent: $UA" "$BASE/agenda" -o after.json
echo "    bytes=$(wc -c < after.json)"
grep -o "\"cuil\":\"$CUIL\"[^}]*" after.json | head -c 400; echo
# 判据: 字节数变大 且 出现 id_contacto / id / canal_creacion:"OBE" / fecha_creacion
sleep 3.5

echo "[3] anonymous DELETE (cleanup) + byte-level restore check"
curl -sS --noproxy '*' -X DELETE -H "User-Agent: $UA" \
  "$BASE/destinatarios?cuil=$CUIL" -o del.json
echo "    -> $(cat del.json)"
sleep 3.5
curl -sS --noproxy '*' -H "User-Agent: $UA" "$BASE/agenda" -o restored.json
echo "    restored bytes=$(wc -c < restored.json) sha256=$(sha256sum restored.json | cut -c1-16)"
# 判据: 与 [0] 的 bytes/sha256 一致

echo "[4] control: business-layer 422 (proves endpoint really queries the store)"
curl -sS --noproxy '*' -o ctl_post.json -w 'POST {} -> %{http_code}\n' -X POST \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' --data '{}' "$BASE/destinatarios"
cat ctl_post.json; echo
sleep 3.5
curl -sS --noproxy '*' -o ctl_del.json -w 'DELETE ghost cuil -> %{http_code}\n' -X DELETE \
  -H "User-Agent: $UA" "$BASE/destinatarios?cuil=27999999993"
cat ctl_del.json; echo
# 判据: 422 + 错误里带 idPersona（数据层实现细节），不是恒定 200