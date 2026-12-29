package main

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed block.html
var blockPageHTML string

const (
	maxBodyScan        = 128 * 1024 // GraphQL query 一般不会太大
	disallowIntrospect = true

	burstWindow   = 60
	burstThresh   = 5
	aclBlockSec   = 30 * 60
	maxTrackedIPs = 50000
	idleEvictSec  = int64(3600)
	sweepInterval = 2 * time.Minute
)

var (
	maxDepth   = 10
	maxAliases = 20
	maxFields  = 500
	maxBatch   = 10
)

// SetPluginConfig 接收主程序从 plugin.yaml 注入的整数阈值。
func SetPluginConfig(options map[string]int) {
	if v := options["depth_limit"]; v >= 2 && v <= 100 {
		maxDepth = v
	}
	if v := options["alias_limit"]; v >= 1 && v <= 1000 {
		maxAliases = v
	}
	if v := options["field_limit"]; v >= 10 && v <= 10000 {
		maxFields = v
	}
	if v := options["batch_limit"]; v >= 1 && v <= 1000 {
		maxBatch = v
	}
}

// graphql 端点匹配子串
var gqlEndpoints = []string{
	"/graphql", "/graphiql", "/api/graphql", "/v1/graphql", "/v2/graphql",
	"/query", "/gql",
}

var (
	hostAddACLBlock func(ip, source, desc string, expireUnix int64) error
	hostGetClientIP func(r *http.Request) string
)

func SetHostAPI(
	addACLBlock func(ip, source, desc string, expireUnix int64) error,
	_ func(ip string) bool,
	getClientIP func(r *http.Request) string,
) {
	hostAddACLBlock = addACLBlock
	hostGetClientIP = getClientIP
}

// ---------------- PluginLogger (WebSocket 实时事件) ----------------
var hostLogEvent func(level, event, ip string, fields map[string]any)

func SetPluginLogger(emit func(level, event, ip string, fields map[string]any)) {
	hostLogEvent = emit
}

func logEvt(level, event, ip string, fields map[string]any) {
	if f := hostLogEvent; f != nil {
		f(level, event, ip, fields)
	}
}

type ipState struct {
	hits      atomic.Int32
	windowTs  atomic.Int64
	lastTouch atomic.Int64
	blocked   atomic.Int64
}

var (
	ipMap       sync.Map
	trackedN    atomic.Int64
	sweeperOnce sync.Once
)

func clientIPFromRequest(r *http.Request) string {
	if hostGetClientIP != nil {
		if ip := strings.TrimSpace(hostGetClientIP(r)); ip != "" {
			return ip
		}
	}
	if v := r.Header.Get("X-Real-IP"); v != "" {
		return strings.TrimSpace(v)
	}
	if v := r.Header.Get("X-Forwarded-For"); v != "" {
		if i := strings.IndexByte(v, ','); i >= 0 {
			return strings.TrimSpace(v[:i])
		}
		return strings.TrimSpace(v)
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func isGQLEndpoint(p string) bool {
	lp := strings.ToLower(p)
	for _, s := range gqlEndpoints {
		if strings.Contains(lp, s) {
			return true
		}
	}
	return false
}

type replayReadCloser struct {
	io.Reader
	io.Closer
}

// snapshotBody 只读取有限前缀并原样恢复流，避免大 GraphQL body 被全量读入内存。
func snapshotBody(r *http.Request) ([]byte, bool) {
	if r.Body == nil {
		return nil, false
	}
	original := r.Body
	body, _ := io.ReadAll(io.LimitReader(original, maxBodyScan+1))
	r.Body = &replayReadCloser{
		Reader: io.MultiReader(bytes.NewReader(body), original),
		Closer: original,
	}
	if len(body) > maxBodyScan {
		return body[:maxBodyScan], true
	}
	return body, false
}

// extractQuery 从 GraphQL 请求中提取 query，并返回批处理数及是否超过扫描上限。
func extractQuery(r *http.Request) (string, int, bool) {
	// GET: ?query=...
	if r.Method == "GET" {
		q := r.URL.Query().Get("query")
		if q == "" {
			return "", 0, false
		}
		return q, 1, false
	}
	ct := strings.ToLower(r.Header.Get("Content-Type"))
	body, tooLarge := snapshotBody(r)
	if tooLarge {
		return "", 0, true
	}
	if len(body) == 0 {
		return "", 0, false
	}
	// application/graphql：body 本身就是 query
	if strings.Contains(ct, "application/graphql") {
		return string(body), 1, false
	}
	// application/json：{"query":"...", ...}
	if strings.Contains(ct, "json") || body[0] == '{' || body[0] == '[' {
		// 批量查询数组：取第一条足以判定 introspection / 深度
		var obj map[string]interface{}
		if err := json.Unmarshal(body, &obj); err == nil {
			if q, ok := obj["query"].(string); ok {
				return q, 1, false
			}
		}
		// 数组形式
		var arr []map[string]interface{}
		if err := json.Unmarshal(body, &arr); err == nil && len(arr) > 0 {
			parts := make([]string, 0, len(arr))
			for _, item := range arr {
				if q, ok := item["query"].(string); ok {
					parts = append(parts, q)
				}
			}
			return strings.Join(parts, "\n"), len(arr), false
		}
	}
	// form-urlencoded：query=...
	if strings.Contains(ct, "urlencoded") {
		_ = r.ParseForm()
		if q := r.Form.Get("query"); q != "" {
			return q, 1, false
		}
	}
	return "", 0, false
}

// analyzeQuery 简易词法扫描：统计深度（未配对的 `{`）、alias 数量（`label:`）、字段数（非空标识符）
type gqlMetrics struct {
	depth      int
	aliases    int
	fields     int
	introspect bool
}

func analyzeQuery(q string) gqlMetrics {
	var m gqlMetrics
	curDepth := 0
	parenDepth := 0
	// introspection 关键字
	lq := strings.ToLower(q)
	if strings.Contains(lq, "__schema") || strings.Contains(lq, "__type(") ||
		strings.Contains(lq, "__typename") && strings.Contains(lq, "introspectionquery") {
		m.introspect = true
	}
	// 粗略扫描
	i := 0
	inStr := byte(0)
	for i < len(q) {
		c := q[i]
		if inStr != 0 {
			if c == '\\' && i+1 < len(q) {
				i += 2
				continue
			}
			if c == inStr {
				inStr = 0
			}
			i++
			continue
		}
		switch c {
		case '"', '\'':
			inStr = c
		case '#':
			// 注释到行尾
			for i < len(q) && q[i] != '\n' {
				i++
			}
			continue
		case '{':
			curDepth++
			if curDepth > m.depth {
				m.depth = curDepth
			}
		case '}':
			if curDepth > 0 {
				curDepth--
			}
		case '(':
			parenDepth++
		case ')':
			if parenDepth > 0 {
				parenDepth--
			}
		case ':':
			// 参数中的 name:value 不属于 alias；alias 只出现在选择集层级。
			if parenDepth == 0 && i > 0 && i+1 < len(q) {
				prev := q[i-1]
				if isIdent(prev) {
					m.aliases++
				}
			}
		}
		if isIdent(c) {
			// 跳过整个标识符，统计为一个 field（粗略）
			m.fields++
			for i < len(q) && isIdent(q[i]) {
				i++
			}
			continue
		}
		i++
	}
	return m
}

func isIdent(b byte) bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') ||
		(b >= '0' && b <= '9') || b == '_'
}

func respondBlock(w http.ResponseWriter, reason string) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("X-Blocked-By", "graphql-guard")
	w.Header().Set("X-Block-Reason", reason)
	w.WriteHeader(http.StatusForbidden)
	_, _ = w.Write([]byte(blockPageHTML))
}

func Handler(w http.ResponseWriter, r *http.Request) (*http.Request, bool) {
	sweeperOnce.Do(startSweeper)

	if !isGQLEndpoint(r.URL.Path) {
		return r, false
	}
	ip := clientIPFromRequest(r)
	if ip == "" {
		return r, false
	}

	q, batchCount, tooLarge := extractQuery(r)
	if tooLarge {
		logEvt("block", "gql_body_limit", ip, map[string]any{"host": r.Host, "limit": maxBodyScan})
		respondBlock(w, "body-limit")
		return nil, true
	}
	if q == "" {
		return r, false
	}
	if batchCount > maxBatch {
		onHit(ip, "batch-flood")
		logEvt("block", "gql_batch", ip, map[string]any{"host": r.Host, "batch": batchCount, "limit": maxBatch})
		respondBlock(w, "batch-limit")
		return nil, true
	}
	m := analyzeQuery(q)

	if disallowIntrospect && m.introspect {
		onHit(ip, "introspection")
		logEvt("block", "gql_introspection", ip, map[string]any{"host": r.Host, "path": r.URL.Path})
		respondBlock(w, "introspection")
		return nil, true
	}
	if m.depth > maxDepth {
		onHit(ip, "depth")
		logEvt("block", "gql_depth", ip, map[string]any{"host": r.Host, "depth": m.depth, "limit": maxDepth})
		respondBlock(w, "depth-exceeded")
		return nil, true
	}
	if m.aliases > maxAliases {
		onHit(ip, "alias-flood")
		logEvt("block", "gql_alias", ip, map[string]any{"host": r.Host, "aliases": m.aliases, "limit": maxAliases})
		respondBlock(w, "alias-flood")
		return nil, true
	}
	if m.fields > maxFields {
		onHit(ip, "field-flood")
		logEvt("block", "gql_field", ip, map[string]any{"host": r.Host, "fields": m.fields, "limit": maxFields})
		respondBlock(w, "field-flood")
		return nil, true
	}
	return r, false
}

func onHit(ip, reason string) {
	now := time.Now().Unix()
	v, ok := ipMap.Load(ip)
	if !ok {
		if trackedN.Load() >= maxTrackedIPs {
			return
		}
		st := &ipState{}
		st.lastTouch.Store(now)
		st.windowTs.Store(now)
		actual, loaded := ipMap.LoadOrStore(ip, st)
		if !loaded {
			trackedN.Add(1)
		}
		v = actual
	}
	st := v.(*ipState)
	st.lastTouch.Store(now)
	if now-st.windowTs.Load() > burstWindow {
		st.windowTs.Store(now)
		st.hits.Store(0)
	}
	hits := st.hits.Add(1)
	if hits >= burstThresh && st.blocked.Load() < now-60 {
		st.blocked.Store(now)
		if hostAddACLBlock != nil {
			go func(p, rs string, h int32) {
				defer func() { _ = recover() }()
				_ = hostAddACLBlock(p, "graphql-guard",
					"graphql: "+rs+" x"+itoa(int(h)), now+aclBlockSec)
			}(ip, reason, hits)
		}
	}
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var buf [8]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(buf[i:])
}

func Init() (string, int, bool, func(http.ResponseWriter, *http.Request) (*http.Request, bool)) {
	return "graphql-guard", 9, true, Handler
}

func startSweeper() {
	go func() {
		t := time.NewTicker(sweepInterval)
		defer t.Stop()
		for range t.C {
			now := time.Now().Unix()
			ipMap.Range(func(k, v any) bool {
				st := v.(*ipState)
				if now-st.lastTouch.Load() > idleEvictSec {
					ipMap.Delete(k)
					trackedN.Add(-1)
				}
				return true
			})
		}
	}()
}
