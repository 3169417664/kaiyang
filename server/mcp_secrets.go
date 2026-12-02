package server

import (
	"encoding/json"
	"strings"
)

// MCP credentials live in MCPServer.Env: for remote servers it is the HTTP
// header map (Authorization, X-QuakeToken, …); for stdio it is the child
// environment. Returning it verbatim to every mcp:read caller leaks API keys.
// The list endpoint masks non-empty values; the save endpoint merges masked
// values back from the stored row so editing other fields never wipes secrets.
const mcpSecretMask = "***"

// redactMCPEnv masks every non-empty env value. Keys stay visible so the UI can
// show which header/env vars are configured. A non-object env (legacy/corrupt)
// is replaced with an empty object rather than leaked.
func redactMCPEnv(raw json.RawMessage) json.RawMessage {
	if len(raw) == 0 {
		return raw
	}
	var env map[string]string
	if err := json.Unmarshal(raw, &env); err != nil {
		return json.RawMessage(`{}`)
	}
	if env == nil {
		return raw
	}
	for k, v := range env {
		if strings.TrimSpace(v) != "" {
			env[k] = mcpSecretMask
		}
	}
	out, err := json.Marshal(env)
	if err != nil {
		return json.RawMessage(`{}`)
	}
	return out
}

// mergeMCPEnv merges an incoming env map into the stored one:
//   - a value equal to the mask keeps the stored value (user did not edit it);
//   - any other value overwrites (including "" to deliberately clear);
//   - keys omitted from the incoming map are preserved, so partial updates
//     (e.g. an agent tool toggling a field) cannot wipe credentials.
//
// An empty/nil incoming env is a partial update: keep the stored env as-is.
func mergeMCPEnv(stored, incoming json.RawMessage) json.RawMessage {
	var old map[string]string
	if len(stored) > 0 {
		_ = json.Unmarshal(stored, &old)
	}
	var in map[string]string
	if len(incoming) > 0 {
		if err := json.Unmarshal(incoming, &in); err != nil {
			// Not an object: do not guess. Returning incoming preserves the
			// caller's explicit intent; SaveMCP will store it as-is.
			return incoming
		}
	}
	if len(in) == 0 && len(old) > 0 {
		out, err := json.Marshal(old)
		if err == nil {
			return out
		}
	}
	// 不给 allocation 传 len(old)+len(in)：条目数来自用户输入，CodeQL 会报
	// 整数溢出（实际不可能到 maxint，但也没必要为这点容量做计算）。
	out := make(map[string]string)
	for k, v := range old {
		out[k] = v
	}
	for k, v := range in {
		if v == mcpSecretMask {
			continue // keep the stored value; drop if it never existed
		}
		out[k] = v
	}
	b, err := json.Marshal(out)
	if err != nil {
		return incoming
	}
	return b
}
