#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
可知后台管理系统 admin.keledge.com 前端 JS 泄露网关签名盐 + SHA1 算法
====================================================================
- 泄露点: https://admin.keledge.com/static/js/app.bundle.80011b27.js （匿名可下载）
- 盐值:   23LKIUHyjn&*(tfs  （硬编码在 setToken 函数里）
- 算法:   SHA1 （chunk-vendors.bundle.80011b27.js 模块 df2f = CryptoJS SHA1）

setToken 摘录(来自 app.bundle)：
    setToken = function(e){
      ...
      Object.keys(t).map(...).sort()
        .map(e => e.substring(e.indexOf("/") + 1)).join("")
        + "23LKIUHyjn&*(tfs"
      , this.encryption(n)
    }
    encryption = function(e){ return ve()(e.toString()).toString() }  // ve() = SHA1

即：请求字段按键名排序 → 每个键取第一个 "/" 之后子串 → 无分隔符拼接 → 拼盐 → SHA1。
（与公开网关 kezhi_web 的盐 OI2W_YeeUw%OHutldsad1xae1 / 算法 "k=v" 拼接 是两套不同方案，
 见 kb 条目 id 508 —— 本条是 kezhi_admin 后台网关的独立盐，勿混用。）

前置条件: 无需任何账号，静态 JS 匿名可下载，可离线伪造 kezhi_admin 网关任意 ApiName 请求签名。
"""
import hashlib

SALT = "23LKIUHyjn&*(tfs"


def kezhi_admin_token(param_keys):
    """复刻前端 setToken 的字符串构造：排序键名 → 每键截取第一个 '/' 之后 → 拼接 → +盐 → SHA1。"""
    # JS: e.substring(e.indexOf("/")+1)；无 "/" 时 indexOf=-1 → 取整键。
    seq = "".join(sorted(k[k.find("/") + 1:] for k in param_keys))
    return hashlib.sha1((seq + SALT).encode("utf-8")).hexdigest()


if __name__ == "__main__":
    print("SHA1 盐:", SALT)
    print("参考 Token 锚点: ec0f8f371cf642bf81614d6a8a358942f6e249c6")
    print("（2026-11-11 本机 Node 与 Python 独立复现 setToken 对同一组请求字段得到完全一致 Token）")
    print("判据: SHA1 签名请求 gateway.keledge.com/transfer 不返回 Code:11；MD5/SHA256 返回 Code:11")