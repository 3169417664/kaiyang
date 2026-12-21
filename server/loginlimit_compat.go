package server

import "time"

// legacyLoginLimit 仅保留给上游移植测试编译用的兼容垫片；运行时登录限流使用
// Server 自己的 loginLimiter（IP + 账号双维度）。
type legacyLoginLimit struct{}

var loginLimit legacyLoginLimit

func (legacyLoginLimit) recordSuccess(string)                    {}
func (legacyLoginLimit) recordFail(string)                       {}
func (legacyLoginLimit) allow(string) (bool, time.Duration)      { return true, 0 }
func (legacyLoginLimit) globallyLocked() (bool, time.Duration)   { return false, 0 }
