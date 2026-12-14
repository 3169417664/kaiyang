package wafcore

import "testing"

// 回归：正常 200 页面里出现 forbidden/safe 这类词时不得判为拦截。
// 这是修复前真实踩到的 bug：guard 的 PostToolUse 把普通页面算成 blocked。
func TestDetectInterception_CleanPageWithBlockWords(t *testing.T) {
	cases := []string{
		"<html>Access Denied 是浏览器默认文案</html>",
		"<p>本文讲 403 Forbidden 的含义</p>",
		"<div>安全防护最佳实践</div>",
		"<title>拦截器设计模式</title>",
	}
	for _, body := range cases {
		in := DetectInterception(200, map[string]string{"content-type": "text/html"}, body)
		if in.IsIntercepted() {
			t.Fatalf("200 page with %q wrongly flagged: %+v", body, in)
		}
	}
}

// 对照：同样的词在非 2xx 上必须判出来（否则就矫枉过正了）。
func TestDetectInterception_BlockWordsOnErrorStatus(t *testing.T) {
	in := DetectInterception(403, nil, "<html>Access Denied</html>")
	if !in.IsIntercepted() || in.Kind != "block-page" {
		t.Fatalf("403 with block words must be flagged, got %+v", in)
	}
}

// 200 上的限流/验证码页仍需判出（CF 挑战页常以 200 返回）。
func TestDetectInterception_RateLimitOn200(t *testing.T) {
	in := DetectInterception(200, nil, "Too many requests, please slow down")
	if !in.IsIntercepted() || in.Kind != "rate-limit" {
		t.Fatalf("200 rate-limit page must be flagged, got %+v", in)
	}
}

func TestDetectInterception_CaptchaOn200(t *testing.T) {
	in := DetectInterception(200, nil, "<div class='geetest_holder'></div>")
	if !in.IsIntercepted() || in.Kind != "captcha" {
		t.Fatalf("200 captcha page must be flagged, got %+v", in)
	}
}