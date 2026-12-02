package server

import (
	"encoding/json"
	"testing"
)

func TestRedactMCPEnvMasksValuesKeepsKeys(t *testing.T) {
	in := json.RawMessage(`{"Authorization":"Bearer secret-token","X-Organization-ID":"org-1","EMPTY":""}`)
	out := redactMCPEnv(in)
	var env map[string]string
	if err := json.Unmarshal(out, &env); err != nil {
		t.Fatalf("redacted env is not JSON: %v", err)
	}
	if env["Authorization"] != mcpSecretMask {
		t.Errorf("Authorization not masked: %q", env["Authorization"])
	}
	if env["X-Organization-ID"] != mcpSecretMask {
		t.Errorf("X-Organization-ID not masked: %q", env["X-Organization-ID"])
	}
	if env["EMPTY"] != "" {
		t.Errorf("empty value should stay visible, got %q", env["EMPTY"])
	}
	if _, ok := env["Authorization"]; !ok {
		t.Error("key should remain visible so the UI can show what is configured")
	}
}

func TestRedactMCPEnvDoesNotLeakNonObject(t *testing.T) {
	// A corrupt/legacy non-object env must not be echoed back verbatim.
	out := redactMCPEnv(json.RawMessage(`["secret"]`))
	if string(out) != `{}` {
		t.Fatalf("non-object env should become {}, got %s", out)
	}
}

func TestMergeMCPEnvKeepsMaskedAndOmittedSecrets(t *testing.T) {
	stored := json.RawMessage(`{"Authorization":"Bearer real","X-Organization-ID":"org-real","OLD":"keep"}`)
	incoming := json.RawMessage(`{"Authorization":"***","X-Organization-ID":"org-new"}`)
	out := mergeMCPEnv(stored, incoming)
	var env map[string]string
	if err := json.Unmarshal(out, &env); err != nil {
		t.Fatalf("merged env is not JSON: %v", err)
	}
	if env["Authorization"] != "Bearer real" {
		t.Errorf("masked Authorization should keep the stored secret, got %q", env["Authorization"])
	}
	if env["X-Organization-ID"] != "org-new" {
		t.Errorf("explicit new value should win, got %q", env["X-Organization-ID"])
	}
	if env["OLD"] != "keep" {
		t.Errorf("keys omitted from a partial update should be preserved, got %q", env["OLD"])
	}
}

func TestMergeMCPEnvEmptyIncomingPreservesStored(t *testing.T) {
	stored := json.RawMessage(`{"Authorization":"Bearer real"}`)
	for _, incoming := range []json.RawMessage{nil, json.RawMessage(`{}`)} {
		out := mergeMCPEnv(stored, incoming)
		var env map[string]string
		if err := json.Unmarshal(out, &env); err != nil {
			t.Fatalf("merged env is not JSON: %v", err)
		}
		if env["Authorization"] != "Bearer real" {
			t.Errorf("incoming=%s wiped the secret: %q", incoming, env["Authorization"])
		}
	}
}

func TestMergeMCPEnvEmptyValueClears(t *testing.T) {
	stored := json.RawMessage(`{"Authorization":"Bearer real"}`)
	out := mergeMCPEnv(stored, json.RawMessage(`{"Authorization":""}`))
	var env map[string]string
	if err := json.Unmarshal(out, &env); err != nil {
		t.Fatal(err)
	}
	if env["Authorization"] != "" {
		t.Errorf("explicit empty value should clear, got %q", env["Authorization"])
	}
}
