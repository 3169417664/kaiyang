package sandbox

import "testing"

func TestIsHostLane(t *testing.T) {
	tests := []struct {
		name    string
		command string
		want    bool
	}{
		// 允许：纯端口扫描。
		{"nmap basic", "nmap -sV -p 1-1000 192.0.2.10", true},
		{"nmap uppercase O", "nmap -O 192.0.2.1", true},
		{"nmap open ports", "nmap --open -p 22,80 192.0.2.1", true},
		{"nmap absolute path", "/usr/bin/nmap -Pn -T4 203.0.113.5", true},
		{"nmap tab separated", "nmap\t-sV\t192.0.2.1", true},
		{"masscan basic", "masscan -p80,443 198.51.100.0/24 --rate 1000", true},
		{"masscan banners", "masscan -p 443 --banners 198.51.100.1", true},
		{"masscan sbin path", "/usr/sbin/masscan --rate 500 -p 1-65535 10.0.0.0/24", true},
		{"surrounding spaces", "  nmap -sV 192.0.2.1  ", true},

		// 拒绝：shell 元字符与命令拼接。
		{"semicolon", "nmap -sV 192.0.2.10; id", false},
		{"and chain", "nmap -sV 192.0.2.10 && id", false},
		{"pipe", "nmap -sV 192.0.2.10 | tee out", false},
		{"command substitution dollar", "nmap $(id)", false},
		{"command substitution backtick", "nmap `id`", false},
		{"redirect", "nmap -sV 192.0.2.10 > /tmp/x", false},
		{"newline injection", "nmap -sV 192.0.2.10\nid", false},
		{"carriage return injection", "nmap -sV 192.0.2.10\rid", false},
		{"quoted argument", "nmap \"-sV\" 192.0.2.10", false},
		{"glob", "nmap -sV 192.0.2.1*", false},

		// 拒绝：NSE 脚本、外部配置、文件输入输出。
		{"nse script", "nmap --script=http-vuln-cve2021-41773 192.0.2.1", false},
		{"nse script args", "nmap --script-args foo=bar -sV 192.0.2.1", false},
		{"nse script timeout", "nmap --script-timeout 30s -sV 192.0.2.1", false},
		{"datadir", "nmap --datadir /tmp/nse 192.0.2.1", false},
		{"output normal", "nmap -oN /tmp/out.txt 192.0.2.1", false},
		{"output xml", "nmap -oX out.xml 192.0.2.1", false},
		{"output grep", "nmap -oG out.gnmap 192.0.2.1", false},
		{"output all", "nmap -oA scan 192.0.2.1", false},
		{"input list", "nmap -iL targets.txt 192.0.2.1", false},
		{"exclude file", "nmap --excludefile /tmp/x 192.0.2.1", false},
		{"masscan config", "masscan -c config.conf 192.0.2.1", false},
		{"masscan script", "masscan --script foo 192.0.2.1", false},

		// 拒绝：非白名单程序。
		{"python", "python -c 'import os'", false},
		{"bash", "bash -c nmap", false},
		{"sudo", "sudo nmap -sV 192.0.2.1", false},
		{"env", "env nmap -sV 192.0.2.1", false},
		{"cd", "cd /tmp", false},
		{"curl", "curl http://192.0.2.1", false},
		{"relative binary", "./nmap -sV 192.0.2.1", false},
		{"task dir binary", "/tmp/nmap -sV 192.0.2.1", false},
		{"dangerous word in args", "nmap -sV sh", false},
		{"empty", "", false},
		{"blank", "   ", false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := IsHostLane(tt.command); got != tt.want {
				t.Fatalf("IsHostLane(%q) = %v, want %v", tt.command, got, tt.want)
			}
		})
	}
}
