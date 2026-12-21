// Command copy 把 stdin 的内容复制到剪切板。
//
// 根据运行环境自动选择方式:
//
//	SSH 会话中: 通过 OSC 52 发送到 tty (ESC ] 52 ; c ; BASE64 BEL)
//	            若同时在 tmux 会话内,用 tmux 透传序列包裹
//	本地(非 SSH,包括本地 tmux): 调用系统剪切板工具
//	            (pbcopy / wl-copy / xclip / xsel / termux-clipboard-set)
//
// 用法:
//
//	echo hello | copy          # 复制 "hello"(去掉尾部换行)
//	cat file   | copy
//	cmd        | copy --raw    # 保留输入原样(不去除尾部换行)
package main

import (
	"encoding/base64"
	"fmt"
	"io"
	"os"
	"os/exec"
	"runtime"
	"strings"
)

const usage = `用法: cmd | copy [--raw]

把 stdin 的内容复制到剪切板。
  --raw   保留输入原样(默认去掉末尾的一个换行)
  -h, --help
          显示本帮助
`

func main() {
	os.Exit(run(os.Args[1:]))
}

func run(args []string) int {
	raw := false
	for _, arg := range args {
		switch arg {
		case "--raw":
			raw = true
		case "-h", "--help":
			fmt.Print(usage)
			return 0
		default:
			fmt.Fprintf(os.Stderr, "copy: 未知参数 %q\n\n%s", arg, usage)
			return 2
		}
	}

	data, err := io.ReadAll(os.Stdin)
	if err != nil {
		fmt.Fprintf(os.Stderr, "copy: 读取 stdin 失败: %v\n", err)
		return 1
	}
	if len(data) == 0 {
		return 0
	}

	// 与原 Python 版一致: 非法 UTF-8 字节替换为 U+FFFD。
	text := strings.ToValidUTF8(string(data), "\uFFFD")
	if !raw {
		text = trimTrailingNewline(text)
	}

	if inSSH() {
		seq := osc52(text)
		if inTmux() {
			seq = tmuxDCS(seq)
		}
		if sendToTTY(seq) {
			return 0
		}
		// 无法写入 tty 时回退本地剪切板工具。
	}

	if copyLocal(text) {
		return 0
	}

	fmt.Fprintln(os.Stderr,
		"copy: 无法发送 OSC 52,且没有可用的剪切板工具 "+
			"(pbcopy/wl-copy/xclip/xsel/termux-clipboard-set)")
	return 1
}

// trimTrailingNewline 去掉末尾的一个换行(LF 或 CRLF)。
func trimTrailingNewline(s string) string {
	switch {
	case strings.HasSuffix(s, "\r\n"):
		return s[:len(s)-2]
	case strings.HasSuffix(s, "\n"):
		return s[:len(s)-1]
	default:
		return s
	}
}

// osc52 构造 OSC 52 序列(不含 tmux 包裹): ESC ] 52 ; c ; BASE64 BEL
func osc52(text string) string {
	enc := base64.StdEncoding.WithPadding(base64.NoPadding)
	return "\x1b]52;c;" + enc.EncodeToString([]byte(text)) + "\x07"
}

// tmuxDCS 用 tmux 透传序列包裹: ESC P tmux; ESC <seq> ESC \
func tmuxDCS(seq string) string {
	return "\x1bPtmux;\x1b" + seq + "\x1b\\"
}

// sendToTTY 把序列写入 /dev/tty,返回是否写入成功。
func sendToTTY(seq string) bool {
	tty, err := os.OpenFile("/dev/tty", os.O_WRONLY, 0)
	if err != nil {
		return false
	}
	defer tty.Close()
	if _, err := io.WriteString(tty, seq); err != nil {
		return false
	}
	return true
}

func inTmux() bool {
	_, ok := os.LookupEnv("TMUX")
	return ok
}

func inSSH() bool {
	for _, k := range []string{"SSH_CONNECTION", "SSH_CLIENT", "SSH_TTY"} {
		if os.Getenv(k) != "" {
			return true
		}
	}
	return false
}

type clipboardTool struct {
	name string
	args []string
}

// copyLocal 调用系统剪切板工具复制,返回是否有工具成功。
func copyLocal(text string) bool {
	for _, tool := range clipboardTools() {
		stdin := strings.NewReader(text)
		cmd := exec.Command(tool.name, tool.args...)
		cmd.Stdin = stdin
		cmd.Stdout = io.Discard
		cmd.Stderr = io.Discard
		if err := cmd.Run(); err == nil {
			return true
		}
	}
	return false
}

func clipboardTools() []clipboardTool {
	// 与 Python 版顺序一致: 先按平台决定候选列表。
	if runtime.GOOS == "darwin" {
		return []clipboardTool{{name: "pbcopy"}}
	}
	if _, ok := os.LookupEnv("TERMUX_VERSION"); ok {
		return []clipboardTool{{name: "termux-clipboard-set"}}
	}
	return []clipboardTool{
		{name: "wl-copy"}, // Wayland
		{name: "xclip", args: []string{"-selection", "clipboard"}}, // X11
		{name: "xsel", args: []string{"--clipboard", "--input"}},   // X11
		{name: "termux-clipboard-set"},                             // Termux
	}
}
