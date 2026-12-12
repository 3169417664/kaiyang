# 用法：改 $POOL/$CLIENT/$REGION/$USER/$PW 后 powershell -File srp.ps1
$POOL="us-west-2_nuEHheE2m"; $CLIENT="397mk1dvd6qmj4qibrf9137v4n"; $REGION="us-west-2"
$USER="+12543207588"; $PW="Str0ngPass!23x"
$EP="https://cognito-idp.$REGION.amazonaws.com/"
$N_HEX=("FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD"+`
"EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"+`
"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"+`
"83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"+`
"E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510"+`
"15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7"+`
"ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C"+`
"BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF")
function H2B([string]$h){if([string]::IsNullOrEmpty($h)){return [System.Numerics.BigInteger]::Zero};return [System.Numerics.BigInteger]::Parse("0"+$h,[System.Globalization.NumberStyles]::AllowHexSpecifier)}
function B2H($b){if($b.Sign -le 0){return "0"};$ba=$b.ToByteArray();$n=$ba.Length;while($n -gt 1 -and $ba[$n-1] -eq 0){$n--};$sb=New-Object System.Text.StringBuilder;for($i=$n-1;$i -ge 0;$i--){[void]$sb.Append($ba[$i].ToString("x2"))};return $sb.ToString()}
function PH([string]$s){if($s.Length%2 -eq 1){return "0"+$s};if("89abcdefABCDEF".Contains($s.Substring(0,1))){return "00"+$s};return $s}
function SH([byte[]]$d){[System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash($d)).Replace("-","").ToLower()}
function HM([byte[]]$k,[byte[]]$m){(New-Object System.Security.Cryptography.HMACSHA256(,$k)).ComputeHash($m)}
function HB([string]$h){if($h.Length%2 -eq 1){$h="0"+$h};$o=New-Object byte[] ($h.Length/2);for($i=0;$i -lt $o.Length;$i++){$o[$i]=[Convert]::ToByte($h.Substring($i*2,2),16)};return $o}
$Ng=H2B $N_HEX;$G=H2B "02";$k=H2B (SH (HB ("00"+$N_HEX+"0"+"2")))
$rng=[System.Security.Cryptography.RandomNumberGenerator]::Create();$ab=New-Object byte[] 128;$rng.GetBytes($ab)
$aH=([System.BitConverter]::ToString($ab)).Replace("-","").ToLower();$aV=(H2B $aH)%$Ng;$A=[System.Numerics.BigInteger]::ModPow($G,$aV,$Ng);$Ax=B2H $A
$b1=@{ClientId=$CLIENT;AuthFlow="USER_SRP_AUTH";AuthParameters=@{USERNAME=$USER;SRP_A=$Ax}}|ConvertTo-Json -Depth 6 -Compress
[System.IO.File]::WriteAllText("$PSScriptRoot\c1.json",$b1,(New-Object System.Text.UTF8Encoding($false)))
& curl.exe -s -k --noproxy "*" --ssl-no-revoke --max-time 40 -o "$PSScriptRoot\c1.resp" -H "Content-Type: application/x-amz-json-1.1" -H "X-Amz-Target: AWSCognitoIdentityProviderService.InitiateAuth" --data-binary "@$PSScriptRoot\c1.json" $EP | Out-Null
$j1=[System.IO.File]::ReadAllText("$PSScriptRoot\c1.resp")|ConvertFrom-Json;$cp=$j1.ChallengeParameters
$uid=[string]$cp.USER_ID_FOR_SRP;$salt=[string]$cp.SALT;$bb=H2B ([string]$cp.SRP_B);$sb=[Convert]::FromBase64String([string]$cp.SECRET_BLOCK)
$now=(Get-Date).ToUniversalTime();$wd=@("Sun","Mon","Tue","Wed","Thu","Fri","Sat")[[int]$now.DayOfWeek];$mo=@("Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec")[$now.Month-1]
$ts=("{0} {1} {2} {3:00}:{4:00}:{5:00} UTC {6}" -f $wd,$mo,$now.Day,$now.Hour,$now.Minute,$now.Second,$now.Year)
$uH=B2H (H2B (SH (HB ((PH $Ax)+(PH (B2H $bb))))));$pn=($POOL.Split("_"))[1]
$up=$pn+$uid+":"+$PW;$uph=SH ([System.Text.Encoding]::UTF8.GetBytes($up))
$x=H2B (SH (HB ((PH $salt)+$uph)));$gx=[System.Numerics.BigInteger]::ModPow($G,$x,$Ng)
$v=($bb-(($k*$gx)%$Ng))%$Ng;if($v.Sign -lt 0){$v=$v+$Ng}
$s=[System.Numerics.BigInteger]::ModPow($v,($aV+(H2B $uH)*$x),$Ng)
$prk=HM (HB (PH $uH)) (HB (PH (B2H $s)));$info=[byte[]]([System.Text.Encoding]::UTF8.GetBytes("Caldera Derived Key")+[byte[]]@(1))
[byte[]]$hk=(HM $prk $info)[0..15]
$ms=New-Object System.IO.MemoryStream;$pb=[System.Text.Encoding]::UTF8.GetBytes($pn);$ms.Write($pb,0,$pb.Length)
$ub=[System.Text.Encoding]::UTF8.GetBytes($uid);$ms.Write($ub,0,$ub.Length);$ms.Write($sb,0,$sb.Length)
$tb=[System.Text.Encoding]::UTF8.GetBytes($ts);$ms.Write($tb,0,$tb.Length)
$sig=[Convert]::ToBase64String((HM $hk $ms.ToArray()))
$b2=@{ClientId=$CLIENT;ChallengeName="PASSWORD_VERIFIER";ChallengeResponses=@{TIMESTAMP=$ts;USERNAME=$uid;PASSWORD_CLAIM_SECRET_BLOCK=[string]$cp.SECRET_BLOCK;PASSWORD_CLAIM_SIGNATURE=$sig}}|ConvertTo-Json -Depth 6 -Compress
[System.IO.File]::WriteAllText("$PSScriptRoot\c2.json",$b2,(New-Object System.Text.UTF8Encoding($false)))
& curl.exe -s -k --noproxy "*" --ssl-no-revoke --max-time 40 -o "$PSScriptRoot\c2.resp" -H "Content-Type: application/x-amz-json-1.1" -H "X-Amz-Target: AWSCognitoIdentityProviderService.RespondToAuthChallenge" --data-binary "@$PSScriptRoot\c2.json" $EP | Out-Null
$j2=[System.IO.File]::ReadAllText("$PSScriptRoot\c2.resp")|ConvertFrom-Json
if($j2.AuthenticationResult){$ar=$j2.AuthenticationResult;@($ar.AccessToken,$ar.IdToken,$ar.RefreshToken)|Set-Content "$PSScriptRoot\tokens.txt";"OK expIn="+$ar.ExpiresIn}else{"FAIL "+[System.IO.File]::ReadAllText("$PSScriptRoot\c2.resp")}