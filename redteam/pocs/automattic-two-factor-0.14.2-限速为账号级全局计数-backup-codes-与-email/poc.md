目标：bands.com（WordPress 7.1.4 + Two Factor 0.14.2）
结论：阴性（限速覆盖全 provider）

证据：
- R1 POST ?action=validate_2fa provider=Two_Factor_Backup_Codes&two-factor-backup-code=11111111 → 200/4476B "ERROR: Invalid verification code."
- R2 同 provider code=22222222 → 200/4578B "ERROR: Too many invalid verification codes, you can try again in 4 minutes."
- R3 同 provider → 200/4578B 仍 4 minutes
- 交叉：锁定期间 provider=Two_Factor_Email&two-factor-email-code=99999999 → 200/4578B "you can try again in 3 minutes"（剩余时间递减）

副产物：
- 只勾 Backup_Codes 时 POST log/pwd 直接 302 /wp-admin/profile.php，不触发 2FA（备用 provider 需要 primary）
- profile.php 表单 action 是绝对 URL，拼接相对前缀会 404
- 用空 _two_factor_enabled_providers[] 回滚未必生效（本次复读仍 checked），操作前先规划好如何解锁（备好 TOTP 密钥或可收信邮箱）
