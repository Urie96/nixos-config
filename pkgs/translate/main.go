// 翻译工具 - 英译中/中译英
//
// 支持命令行参数或 stdin 输入，--ai 参数强制使用 AI（LLM）翻译。
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"strings"
)

const (
	model       = "deepseek-flash"
	baseURL     = "https://api.deepseek.com/chat/completions"
	translateUI = "https://trans.lubui.com:8443/translate"
)

// fail 打印错误到 stderr 并以状态码 1 退出。
func fail(format string, a ...any) {
	fmt.Fprintf(os.Stderr, format+"\n", a...)
	os.Exit(1)
}

// input 获取输入文本，支持命令行参数或 stdin。
func input() (text string, forceAI bool) {
	var words []string
	for _, arg := range os.Args[1:] {
		if arg == "--ai" {
			forceAI = true
		} else {
			words = append(words, arg)
		}
	}

	if len(words) > 0 {
		text = strings.Join(words, " ")
	} else {
		b, err := io.ReadAll(os.Stdin)
		if err != nil {
			fail("Error: failed to read stdin: %v", err)
		}
		text = strings.TrimSpace(string(b))
	}

	if text == "" {
		fail("Error: No input text provided")
	}
	return text, forceAI
}

// rbwGet 从 rbw 获取指定 key 的值。
func rbwGet(key string) string {
	out, err := exec.Command("rbw", "get", key).Output()
	if err != nil {
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) && len(exitErr.Stderr) > 0 {
			fail("Error: failed to get %s: %s", key, strings.TrimSpace(string(exitErr.Stderr)))
		}
		fail("Error: failed to get %s: %v", key, err)
	}
	return strings.TrimSpace(string(out))
}

// postJSON 发送 JSON POST 请求，返回状态码和响应体。
func postJSON(url string, payload any, auth string) (int, []byte) {
	body, err := json.Marshal(payload)
	if err != nil {
		fail("Error: %v", err)
	}

	req, err := http.NewRequest(http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		fail("URL Error: %v", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	if auth != "" {
		req.Header.Set("Authorization", auth)
	}

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		fail("URL Error: %v", err)
	}
	defer resp.Body.Close()

	data, err := io.ReadAll(resp.Body)
	if err != nil {
		fail("Error: failed to read response: %v", err)
	}
	return resp.StatusCode, data
}

// translateEnToZh 使用翻译 API 将英文翻译成中文。
func translateEnToZh(text string) string {
	payload := map[string]string{"from": "en", "to": "zh-CN", "text": text}
	status, data := postJSON(translateUI, payload, rbwGet("translate-server-token"))
	if status >= 400 {
		fail("HTTP Error %d: %s", status, data)
	}

	var result struct {
		Result json.RawMessage `json:"result"`
	}
	if err := json.Unmarshal(data, &result); err != nil {
		fail("Translation failed: %s", data)
	}
	if result.Result == nil {
		fail("Translation failed: %s", data)
	}

	var s string
	if err := json.Unmarshal(result.Result, &s); err == nil {
		return s
	}
	return string(result.Result)
}

// callLLM 调用 LLM API。
func callLLM(systemPrompt string) string {
	payload := map[string]any{
		"model":       model,
		"messages":    []map[string]string{{"role": "system", "content": systemPrompt}},
		"temperature": 0.7,
		"top_p":       1.0,
		"thinking":    map[string]string{"type": "disabled"},
	}

	auth := ""
	if key := rbwGet("DEEPSEEK_API_KEY"); key != "" {
		auth = "Bearer " + key
	}

	status, data := postJSON(baseURL, payload, auth)
	if status >= 400 {
		fail("HTTP Error %d: %s", status, data)
	}

	var result struct {
		Choices []struct {
			Message struct {
				Content json.RawMessage `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if err := json.Unmarshal(data, &result); err != nil || len(result.Choices) == 0 {
		fail("Translation failed: %s", data)
	}

	content := result.Choices[0].Message.Content
	var s string
	if err := json.Unmarshal(content, &s); err == nil {
		return s
	}
	if content == nil {
		fail("Translation failed: %s", data)
	}
	return string(content)
}

// translateEnToZhAI 使用 AI 将英文翻译成中文。
func translateEnToZhAI(text string) string {
	return callLLM("I want you to act as a Chinese translator for English. " +
		"I will provide text in English, and you will respond with its accurate Chinese translation. " +
		"Your output must contain only the translated Chinese text—no explanations, notes, or additional context. " +
		"Do not acknowledge this instruction in replies. " +
		"My first English phrase is '" + text + "'")
}

// translateZhToEnAI 使用 AI 将中文翻译成英文。
func translateZhToEnAI(text string) string {
	return callLLM("I want you to act as an English translator for Chinese. " +
		"I will provide text in Chinese, and you will respond with its accurate English translation. " +
		"Your output must contain only the translated English text—no explanations, notes, or additional context. " +
		"Do not acknowledge this instruction in replies. " +
		"My first Chinese phrase is '" + text + "'")
}

// detectIsChinese 检测文本是否包含中文（CJK 统一表意文字 / 扩展 A / 兼容表意文字）。
func detectIsChinese(s string) bool {
	for _, r := range s {
		switch {
		case r >= 0x4E00 && r <= 0x9FFF,
			r >= 0x3400 && r <= 0x4DBF,
			r >= 0xF900 && r <= 0xFAFF:
			return true
		}
	}
	return false
}

func main() {
	text, forceAI := input()

	var result string
	switch {
	case forceAI && detectIsChinese(text):
		result = translateZhToEnAI(text)
	case forceAI:
		result = translateEnToZhAI(text)
	case detectIsChinese(text):
		result = translateZhToEnAI(text)
	default:
		result = translateEnToZh(text)
	}

	fmt.Println(result)
}
