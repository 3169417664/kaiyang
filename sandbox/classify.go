package sandbox

import (
	"path/filepath"
	"strings"
)

// hostLaneMetaChars 是 host lane 明确拒绝的 shell 元字符。
// 引号、反斜杠、通配符、波浪号、井号也一并拒绝：host lane 最终仍走
// bash -c，任何可能触发 shell 解释或路径展开的字符都不放行。
const hostLaneMetaChars = ";&|$(){}<>'\"\\`#*?[]~!"

var allowedHostLaneBinaries = map[string]bool{
	"nmap":    true,
	"masscan": true,
}

// 标准系统目录下的 nmap/masscan 才允许显式路径调用；
// ./nmap、/tmp/nmap 这类任务目录内的同名二进制一律拒绝。
var allowedHostLaneBinDirs = map[string]bool{
	"/usr/bin":        true,
	"/bin":            true,
	"/sbin":           true,
	"/usr/sbin":       true,
	"/usr/local/bin":  true,
	"/usr/local/sbin": true,
}

// deniedHostLaneWords 覆盖 shell、解释器、提权/横向/写文件等危险程序名。
// 这些词出现在参数里也拒绝——host lane 只允许纯端口扫描，不确定就 false。
var deniedHostLaneWords = map[string]bool{
	"cd": true, "pushd": true, "popd": true,
	"sudo": true, "doas": true, "su": true, "env": true,
	"bash": true, "sh": true, "zsh": true, "dash": true, "ksh": true,
	"fish": true, "csh": true, "tcsh": true, "busybox": true,
	"python": true, "python2": true, "python3": true,
	"perl": true, "ruby": true, "node": true, "nodejs": true,
	"php": true, "lua": true, "java": true,
	"curl": true, "wget": true,
	"nc": true, "ncat": true, "netcat": true, "socat": true,
	"ssh": true, "scp": true, "sftp": true, "rsync": true,
	"eval": true, "exec": true, "source": true, ".": true,
	"xargs": true, "find": true, "awk": true, "sed": true,
	"make": true, "gcc": true, "cc": true, "g++": true, "go": true,
	"docker": true, "podman": true, "kubectl": true,
	"systemctl": true, "service": true,
	"chmod": true, "chown": true, "chattr": true,
	"rm": true, "mv": true, "cp": true, "ln": true, "dd": true, "tee": true,
	"kill": true, "pkill": true, "killall": true,
	"mount": true, "umount": true, "nsenter": true, "unshare": true,
	"chroot": true, "setcap": true, "insmod": true, "modprobe": true,
	"iptables": true, "nft": true, "tc": true, "ip": true,
	"ifconfig": true, "route": true, "arp": true,
	"tcpdump": true, "tshark": true, "gdb": true, "strace": true, "ltrace": true,
}

// IsHostLane 判断 command 是否属于可走宿主执行的纯端口扫描。
//
// 规则是保守白名单：第一个 token 必须是 nmap/masscan（或标准目录下的绝对路径），
// 不得含 shell 元字符，不得携带脚本、外部配置、文件输入/输出等参数。
// 任何不确定的命令返回 false，由调用方回落到沙箱。
func IsHostLane(command string) bool {
	if strings.TrimSpace(command) == "" {
		return false
	}
	for i := 0; i < len(command); i++ {
		c := command[i]
		if c < 0x20 && c != '\t' {
			return false
		}
		if c == 0x7f {
			return false
		}
	}
	if strings.ContainsAny(command, hostLaneMetaChars) {
		return false
	}

	fields := strings.Fields(command)
	if len(fields) == 0 {
		return false
	}
	if !allowedHostLaneBinary(fields[0]) {
		return false
	}

	for _, f := range fields {
		if forbiddenHostLaneFlag(f) || deniedHostLaneWord(f) {
			return false
		}
	}
	return true
}

func allowedHostLaneBinary(tok string) bool {
	base := strings.ToLower(filepath.Base(filepath.FromSlash(tok)))
	base = strings.TrimSuffix(base, ".exe")
	if !allowedHostLaneBinaries[base] {
		return false
	}
	if !strings.ContainsAny(tok, `/\`) {
		return true
	}
	// 显式路径只允许标准系统目录，防止执行任务目录里的同名恶意二进制。
	// 用 ToSlash 归一化，保证 Windows 上测试与 Linux 运行时判断一致。
	return allowedHostLaneBinDirs[filepath.ToSlash(filepath.Dir(filepath.FromSlash(tok)))]
}

// forbiddenHostLaneFlag 拒绝 NSE 脚本、外部配置、文件输入与各类文件输出。
// 任务目录上下文在分类阶段不可知，因此所有输出/输入文件参数一律拒绝；
// 扫描结果走 stdout 由调用方捕获。
func forbiddenHostLaneFlag(tok string) bool {
	lower := strings.ToLower(tok)

	if strings.Contains(lower, "--script") || // --script / --script-args / --script-timeout ...
		strings.HasPrefix(lower, "--datadir") ||
		strings.HasPrefix(lower, "--config") ||
		strings.HasPrefix(lower, "--excludefile") ||
		strings.HasPrefix(lower, "--resume") ||
		strings.HasPrefix(lower, "--output-") {
		return true
	}
	// -oN / -oX / -oG / -oA / -oS / -oJ / -oB / -oL ...
	// 注意 -O（大写，OS 检测）不是输出参数。
	if len(tok) >= 2 && tok[0] == '-' && tok[1] == 'o' {
		return true
	}
	// nmap -iL <file>、masscan -c <config>
	if strings.HasPrefix(tok, "-iL") || tok == "-c" {
		return true
	}
	return false
}

func deniedHostLaneWord(tok string) bool {
	w := strings.ToLower(tok)
	if w == "" {
		return false
	}
	base := strings.ToLower(filepath.Base(filepath.FromSlash(w)))
	return deniedHostLaneWords[w] || deniedHostLaneWords[base]
}
