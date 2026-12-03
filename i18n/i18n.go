// Package i18n 是前后端共用的文案表：用户可见的文案都从这里取。
//
// 文案存在同目录的 zh-cn.lang / en-us.lang（JSON），源语言是简体中文；
// 语言由请求的 Accept-Language 决定，不持久化、不跟账号。
// 未知键原样返回键名，漏配一眼就能看出来。
package i18n

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"strings"
)

type Lang string

const (
	ZhHans Lang = "zh-Hans"
	En     Lang = "en"
)

// Default 是认不出请求语言时的兜底，也是源语言。
const Default = ZhHans

//go:embed zh-cn.lang
var zhSource []byte

//go:embed en-us.lang
var enSource []byte

var catalog = map[Lang]map[string]string{
	ZhHans: decode("zh-cn.lang", zhSource),
	En:     decode("en-us.lang", enSource),
}

// decode 解析一份语言文件；文件是编译期嵌进来的，坏数据属于编码错误，直接崩。
func decode(name string, source []byte) map[string]string {
	var messages map[string]string
	if err := json.Unmarshal(source, &messages); err != nil {
		panic(fmt.Sprintf("i18n: %s 不是合法 JSON: %v", name, err))
	}
	return messages
}

// Parse 从 Accept-Language 里挑一档支持的语言：按出现顺序找第一个 zh* / en*，
// 一个都不认得就用默认（也是源语言）。
func Parse(header string) Lang {
	for part := range strings.SplitSeq(header, ",") {
		tag := strings.ToLower(strings.TrimSpace(strings.SplitN(part, ";", 2)[0]))
		switch {
		case strings.HasPrefix(tag, "en"):
			return En
		case strings.HasPrefix(tag, "zh"):
			return ZhHans
		}
	}
	return Default
}

// T 取文案；键不在表里就原样返回键名，不做 fallback。
func T(lang Lang, key string) string {
	messages, ok := catalog[lang]
	if !ok {
		messages = catalog[Default]
	}
	if text, ok := messages[key]; ok {
		return text
	}
	return key
}
