package main

import (
	"fmt"
	"html"
	"net/http"
	"net/url"
	"regexp"
	"strings"
)

var imageSlot = regexp.MustCompile(`WECHATIMGPH_[0-9]+`)

func validImages(in draftInput) bool {
	slots := imageSlot.FindAllString(in.Content, -1)
	if len(slots) != len(in.Images) || len(slots) > 20 || strings.Count(in.Content, "WECHATIMGPH_") != len(slots) {
		return false
	}
	for i, b := range in.Images {
		kind := http.DetectContentType(b)
		if len(b) > 1<<20 || (kind != "image/png" && kind != "image/jpeg") || slots[i] != fmt.Sprintf("WECHATIMGPH_%d", i+1) {
			return false
		}
	}
	return true
}

func cdnImage(link string) bool {
	u, e := url.Parse(link)
	return e == nil && (u.Scheme == "https" || u.Scheme == "http") && u.User == nil && u.Host == "mmbiz.qpic.cn" && len(u.Path) > 1
}

// Replace complete markers in one pass so slot 1 never consumes slot 10.
func embedImages(content string, links []string) string {
	i := 0
	return imageSlot.ReplaceAllStringFunc(content, func(string) string {
		src := html.EscapeString(links[i])
		i++
		return `<img src="` + src + `" style="display:block;width:100%;height:auto;margin:0 auto;" />`
	})
}
