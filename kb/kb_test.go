package kb

// kb_test.go —— 用 ARTEX-pro 官方宣称的数字做回归校验。
//
// 这些数字不是随便定的，是包内「功能介绍.html」逐项列出的官方规模：
//   武器库 40,803 / Nuclei 14,244 / MSF 5,057 / Payload 8,775
//
// 测试失败意味着：要么 embed 数据丢了，要么清洗逻辑改了去重口径。
// 两种情况都必须人工确认，不能让构建静默通过。

import (
	"strings"
	"testing"
)

func TestStatsMatchesOfficial(t *testing.T) {
	s := Stats_()
	if s.Weapons != 40803 {
		t.Errorf("武器库 %d 条，官方 40803", s.Weapons)
	}
	if s.MSF != 5057 {
		t.Errorf("MSF %d 条，官方 5057", s.MSF)
	}
	// nuclei / payload 官方数字是原始行数，去重后必然更少，只校验下界
	if s.Nuclei < 10000 {
		t.Errorf("Nuclei %d 条，低于 10000，疑似数据丢失", s.Nuclei)
	}
	if s.Payloads < 6000 {
		t.Errorf("Payload %d 条，低于 6000，疑似数据丢失", s.Payloads)
	}
}

func TestSearchWeaponsChinese(t *testing.T) {
	// 中文产品名是这批数据最独特的价值：模型自己想不到 weaver/ecology
	got := SearchWeapons("泛微 bsh rce", 5)
	if len(got) == 0 {
		t.Fatal("查「泛微 bsh rce」无结果")
	}
	if got[0].Code != "weaver-bsh-rce" {
		t.Errorf("首条应是 weaver-bsh-rce，实际 %s", got[0].Code)
	}
	if !strings.Contains(got[0].Path, "BshServlet") {
		t.Errorf("首条 path 应含 BshServlet，实际 %q", got[0].Path)
	}
}

func TestSearchWeaponsEnglish(t *testing.T) {
	got := SearchWeapons("spring gateway", 3)
	if len(got) == 0 {
		t.Fatal("查「spring gateway」无结果")
	}
	found := false
	for _, w := range got {
		if w.Code == "spring-gateway-rce" {
			found = true
			break
		}
	}
	if !found {
		t.Errorf("前 3 条里应有 spring-gateway-rce，实际 %v", codes(got))
	}
}

func TestFindCVE(t *testing.T) {
	got := FindCVE("CVE-2021-44228")
	if len(got) == 0 {
		t.Fatal("CVE-2021-44228 无关联武器")
	}
	// 大小写不敏感
	lower := FindCVE("cve-2021-44228")
	if len(lower) != len(got) {
		t.Errorf("大小写查询结果不一致：%d vs %d", len(got), len(lower))
	}
}

func TestByType(t *testing.T) {
	got := ByType("rce", 10)
	if len(got) != 10 {
		t.Fatalf("ByType(rce, 10) 返回 %d 条", len(got))
	}
	for _, w := range got {
		if w.Type != "rce" {
			t.Errorf("类型不符：%s 类型 %q", w.Code, w.Type)
		}
	}
}

func TestTypesNonEmpty(t *testing.T) {
	m := Types()
	if len(m) < 8 {
		t.Errorf("类型只有 %d 种，疑似数据异常", len(m))
	}
	if m["rce"] < 5000 {
		t.Errorf("rce 类型只有 %d 条，官方应上万", m["rce"])
	}
}

func TestSearchPayload(t *testing.T) {
	got := SearchPayload("IIS Machine", 3)
	if len(got) == 0 {
		t.Fatal("查 payload「IIS Machine」无结果")
	}
	if !strings.Contains(got[0].Path, "IIS") {
		t.Errorf("payload path 不含 IIS：%q", got[0].Path)
	}
}

func TestSearchNuclei(t *testing.T) {
	got := SearchNuclei("log4j", 3)
	if len(got) == 0 {
		t.Fatal("查 nuclei「log4j」无结果")
	}
	for _, n := range got {
		blob := strings.ToLower(n.Name + n.Tags + n.Desc + n.Path)
		if !strings.Contains(blob, "log4j") && !strings.Contains(blob, "log4shell") {
			t.Errorf("结果与 log4j 无关：%s", n.Name)
		}
	}
}

func TestSearchMSF(t *testing.T) {
	got := SearchMSF("smb", 3)
	if len(got) == 0 {
		t.Fatal("查 msf「smb」无结果")
	}
	for _, m := range got {
		if !strings.HasPrefix(m.Path, "auxiliary/") && !strings.HasPrefix(m.Path, "exploit/") {
			t.Errorf("msf path 前缀异常：%q", m.Path)
		}
	}
}

func TestSummaryFormat(t *testing.T) {
	s := Summary()
	for _, want := range []string{"40803", "6693", "11096", "5057"} {
		if !strings.Contains(s, want) {
			t.Errorf("Summary 缺 %s：%q", want, s)
		}
	}
}

func TestTokenize(t *testing.T) {
	cases := map[string][]string{
		// 单字符 token（如 e-cology 里的 "e"）按设计被过滤（长度 >= 2 才入索引），
		// 这是有意的：单字母 token 会让倒排索引膨胀，检索价值几乎为零。
		"泛微 e-cology":          {"泛微", "cology"},
		"CVE-2021-44228":       {"cve", "2021", "44228"},
		"spring/cloud/gateway": {"spring", "cloud", "gateway"},
	}
	for in, want := range cases {
		got := tokenize(in)
		if len(got) != len(want) {
			t.Errorf("tokenize(%q) = %v，期望 %v", in, got, want)
			continue
		}
		for i := range want {
			if got[i] != want[i] {
				t.Errorf("tokenize(%q)[%d] = %q，期望 %q", in, i, got[i], want[i])
			}
		}
	}
}

func codes(ws []Weapon) []string {
	out := make([]string, len(ws))
	for i, w := range ws {
		out[i] = w.Code
	}
	return out
}

// 本移植只带 A 轨（embed 四库）；B 轨（CVE×CPE/OSV 大库）未引入，
// 对应测试随 bigquery.go 一起去掉了。
