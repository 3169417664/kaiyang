package tool

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestNewWebSearchConfig(t *testing.T) {
	if _, err := NewWebSearch(WebSearchConfig{Backend: "ddgs"}); err != nil {
		t.Fatalf("ddgs backend should build: %v", err)
	}
	if _, err := NewWebSearch(WebSearchConfig{}); err != nil {
		t.Fatalf("empty backend should default to ddgs: %v", err)
	}
	if _, err := NewWebSearch(WebSearchConfig{Backend: "brave-free"}); err == nil {
		t.Fatal("brave-free without key should error")
	}
	if _, err := NewWebSearch(WebSearchConfig{Backend: "brave-free", BraveAPIKey: "k"}); err != nil {
		t.Fatalf("brave-free with key should build: %v", err)
	}
	if _, err := NewWebSearch(WebSearchConfig{Backend: "nope"}); err == nil {
		t.Fatal("unknown backend should error")
	}
}

func TestDDGSSearchParse(t *testing.T) {
	// Minimal fixture mimicking the html.duckduckgo.com/html/ result markup,
	// including the //duckduckgo.com/l/?uddg= redirect wrapper.
	page := `<html><body>
	<div class="result">
	  <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa&rut=x">First Result</a>
	  <a class="result__snippet">First snippet text.</a>
	</div>
	<div class="result">
	  <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fb">Second Result</a>
	  <a class="result__snippet">Second snippet.</a>
	</div>
	</body></html>`
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := r.ParseForm(); err != nil || r.Form.Get("q") == "" {
			t.Errorf("expected form q param, got err=%v form=%v", err, r.Form)
		}
		w.Header().Set("Content-Type", "text/html")
		_, _ = w.Write([]byte(page))
	}))
	defer srv.Close()

	p := &ddgsProvider{client: srv.Client(), endpoint: srv.URL}
	res, err := p.Search(context.Background(), "test query", 5)
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	if len(res) != 2 {
		t.Fatalf("want 2 results, got %d: %+v", len(res), res)
	}
	if res[0].URL != "https://example.com/a" {
		t.Errorf("uddg redirect not unwrapped: %q", res[0].URL)
	}
	if res[0].Title != "First Result" || res[0].Description != "First snippet text." {
		t.Errorf("bad result[0]: %+v", res[0])
	}
	if res[0].Position != 1 || res[1].Position != 2 {
		t.Errorf("positions not 1-indexed: %d %d", res[0].Position, res[1].Position)
	}

	// limit is honored.
	res, _ = p.Search(context.Background(), "test", 1)
	if len(res) != 1 {
		t.Errorf("limit=1 should yield 1 result, got %d", len(res))
	}
}

func TestBraveSearchParse(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if got := r.Header.Get("X-Subscription-Token"); got != "secret-key" {
			t.Errorf("missing/incorrect auth header: %q", got)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"web":{"results":[
			{"title":"T1","url":"https://a.example","description":"D1"},
			{"title":"T2","url":"https://b.example","description":"D2"}
		]}}`))
	}))
	defer srv.Close()

	p := &braveProvider{apiKey: "secret-key", client: srv.Client(), endpoint: srv.URL}
	res, err := p.Search(context.Background(), "q", 5)
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	if len(res) != 2 || res[0].Title != "T1" || res[1].URL != "https://b.example" {
		t.Fatalf("bad parse: %+v", res)
	}
	if res[0].Position != 1 {
		t.Errorf("position not 1-indexed: %d", res[0].Position)
	}
}

func TestBraveHTTPError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
	}))
	defer srv.Close()
	p := &braveProvider{apiKey: "k", client: srv.Client(), endpoint: srv.URL}
	if _, err := p.Search(context.Background(), "q", 5); err == nil {
		t.Fatal("expected error on HTTP 401")
	}
}

func TestUnwrapDDGHref(t *testing.T) {
	cases := map[string]string{
		"//duckduckgo.com/l/?uddg=https%3A%2F%2Fx.com%2Fy&rut=z": "https://x.com/y",
		"https://plain.example/path":                             "https://plain.example/path",
		"":                                                       "",
	}
	for in, want := range cases {
		if got := unwrapDDGHref(in); got != want {
			t.Errorf("unwrapDDGHref(%q) = %q, want %q", in, got, want)
		}
	}
	// Sanity: url encoding round-trips as expected.
	if _, err := url.Parse("//duckduckgo.com/l/?uddg=x"); err != nil {
		t.Fatal(err)
	}
}

func TestDeepSeekConfigValidation(t *testing.T) {
	full := WebSearchConfig{Backend: "deepseek", DeepSeekBaseURL: "https://api.deepseek.com/anthropic", DeepSeekAPIKey: "k"}
	if _, err := NewWebSearch(full); err != nil {
		t.Fatalf("configured deepseek backend should build: %v", err)
	}
	// The base URL defaults to the official root and the model is optional now
	// that this backend calls the search API directly.
	if _, err := NewWebSearch(WebSearchConfig{Backend: "deepseek", DeepSeekAPIKey: "k"}); err != nil {
		t.Fatalf("deepseek backend with a key and default base should build: %v", err)
	}
	if _, err := NewWebSearch(WebSearchConfig{Backend: "deepseek", DeepSeekBaseURL: "https://api.deepseek.com"}); err == nil {
		t.Fatal("deepseek backend without a key should error")
	}
}

func TestDeepSeekSearchURL(t *testing.T) {
	cases := map[string]string{
		"https://api.deepseek.com":                       "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/":                      "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1":                    "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1/":                   "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1/tools":              "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1/tools/search":       "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1/chat/completions":   "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/v1/messages?x=1#frag":  "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/anthropic":             "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/anthropic/":            "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/anthropic/v1":          "https://api.deepseek.com/v1/tools/search",
		"https://api.deepseek.com/anthropic/v1/messages": "https://api.deepseek.com/v1/tools/search",
		"api.deepseek.com":                               "https://api.deepseek.com/v1/tools/search",
		// Proxy path prefixes are preserved: only the API suffix is replaced.
		"https://gw.example.com/ds":           "https://gw.example.com/ds/v1/tools/search",
		"https://gw.example.com/ds/v1":        "https://gw.example.com/ds/v1/tools/search",
		"https://gw.example.com/anthropic":    "https://gw.example.com/anthropic/v1/tools/search",
		"https://gw.example.com/anthropic/v1": "https://gw.example.com/anthropic/v1/tools/search",
	}
	for in, want := range cases {
		if got := deepseekSearchURL(in); got != want {
			t.Errorf("deepseekSearchURL(%q) = %q, want %q", in, got, want)
		}
	}
	if got := deepseekSearchURL("  "); got != "https://api.deepseek.com/v1/tools/search" {
		t.Errorf("empty base should default to the official root, got %q", got)
	}
}

func TestDeepSeekSearchRequestAndParse(t *testing.T) {
	var gotAuth, gotPath, gotMethod string
	var gotBody struct {
		Query       string `json:"query"`
		Count       int    `json:"count"`
		NeedContent bool   `json:"need_content"`
	}
	long := strings.Repeat("长", 1000)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		gotPath = r.URL.Path
		gotMethod = r.Method
		if err := json.NewDecoder(r.Body).Decode(&gotBody); err != nil {
			t.Errorf("decode request: %v", err)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"results":[
			{"title":"First","url":"https://a.example/1","snippet":"short snippet"},
			{"title":"Dup","url":"https://a.example/1","snippet":"dup"},
			{"title":"No URL","url":""},
			{"title":"","url":"https://b.example/2","summary":"summary text"},
			{"title":"Long","url":"https://c.example/3","content":"`+long+`"},
			{"title":"Beyond","url":"https://d.example/4"}
		]}`)
	}))
	defer srv.Close()

	prov, err := newSearchProvider(WebSearchConfig{
		Backend:         "deepseek",
		DeepSeekBaseURL: srv.URL + "/v1",
		DeepSeekAPIKey:  "secret-key",
	})
	if err != nil {
		t.Fatalf("build provider: %v", err)
	}
	got, err := prov.Search(context.Background(), "find me", 3)
	if err != nil {
		t.Fatalf("search: %v", err)
	}
	if gotMethod != http.MethodPost || gotPath != "/v1/tools/search" {
		t.Errorf("request = %s %s, want POST /v1/tools/search", gotMethod, gotPath)
	}
	if gotAuth != "Bearer secret-key" {
		t.Errorf("Authorization = %q", gotAuth)
	}
	if gotBody.Query != "find me" || gotBody.Count != 3 || !gotBody.NeedContent {
		t.Errorf("request body wrong: %+v", gotBody)
	}
	if len(got) != 3 {
		t.Fatalf("want 3 results (dup/empty-URL/beyond-limit dropped), got %d: %+v", len(got), got)
	}
	if got[0].Title != "First" || got[0].Description != "short snippet" || got[0].Position != 1 {
		t.Errorf("first result wrong: %+v", got[0])
	}
	// Empty title falls back to the host; summary is used when snippet is empty.
	if got[1].Title != "b.example" || got[1].Description != "summary text" {
		t.Errorf("second result wrong: %+v", got[1])
	}
	// Page content is capped so one hit cannot flood later model turns.
	if n := len([]rune(got[2].Description)); n != deepseekPerResultRunes {
		t.Errorf("long description should be capped at %d runes, got %d", deepseekPerResultRunes, n)
	}
}

func TestDeepSeekSearchHTTPAndAPIErrors(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
		_, _ = io.WriteString(w, `{"error":{"message":"invalid api key"}}`)
	}))
	defer srv.Close()
	prov, err := newSearchProvider(WebSearchConfig{Backend: "deepseek", DeepSeekBaseURL: srv.URL, DeepSeekAPIKey: "k"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := prov.Search(context.Background(), "q", 5); err == nil || !strings.Contains(err.Error(), "HTTP 401") || !strings.Contains(err.Error(), "invalid api key") {
		t.Fatalf("HTTP error should carry status and body, got %v", err)
	}

	if _, err := parseDeepSeekResults([]byte(`{"error":{"message":"quota exhausted"}}`), 5); err == nil || !strings.Contains(err.Error(), "quota exhausted") {
		t.Fatalf("API error payload should surface, got %v", err)
	}
	if _, err := parseDeepSeekResults([]byte(`not json`), 5); err == nil {
		t.Fatal("malformed payload should error")
	}
}

func TestDeepSeekDescriptionBudget(t *testing.T) {
	var b strings.Builder
	b.WriteString(`{"results":[`)
	for i := 0; i < 30; i++ {
		if i > 0 {
			b.WriteString(",")
		}
		fmt.Fprintf(&b, `{"title":"r%d","url":"https://h%d.example/","content":"%s"}`, i, i, strings.Repeat("x", 1000))
	}
	b.WriteString(`]}`)
	got, err := parseDeepSeekResults([]byte(b.String()), 30)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 30 {
		t.Fatalf("want 30 results, got %d", len(got))
	}
	total := 0
	for _, r := range got {
		total += len([]rune(r.Description))
	}
	if total > deepseekDescriptionBudget {
		t.Fatalf("descriptions exceed global budget: %d > %d", total, deepseekDescriptionBudget)
	}
	if total != deepseekDescriptionBudget {
		t.Fatalf("budget should be fully used, got %d", total)
	}
	if got[len(got)-1].Description != "" {
		t.Fatalf("results past the budget should keep URL/title but drop description, got %q", got[len(got)-1].Description)
	}
}
