package server

import "testing"

// 乱码防呆：正常中文必须放行，典型乱码必须拦下。
// 这段文本会拼进每个执行 Agent 的系统提示，写坏了没人会再检查，只能在入口挡。
func TestLooksMojibake(t *testing.T) {
	ok := []string{
		"所有回复使用简体中文；执行动作前先说明目的与范围；不主动扩大授权范围。",
		"",
		"Be concise. Reply in Chinese.",
	}
	for _, s := range ok {
		if bad, why := looksMojibake(s); bad {
			t.Errorf("正常文本被误判为乱码: %q (%s)", s, why)
		}
	}
	bad := []string{
		"���лظ�ʹ�ü������ģ�ִ��ǰ��˵��Ŀ�ġ�", // 实际存进过测试机的那一条
		"所有回复使用��中文",
	}
	for _, s := range bad {
		if b, _ := looksMojibake(s); !b {
			t.Errorf("乱码未被拦截: %q", s)
		}
	}
}
