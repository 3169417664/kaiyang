package server

// 出口敏感指纹：把平台密钥注册进 guard.EgressGuard，agent 把密钥写进命令/URL/请求体
// 外发时直接 deny（只存哈希，不落原文）。启动与 LLM 配置变更时刷新。

func (s *Server) refreshEgressFingerprints() {
	if s == nil || s.m == nil || s.m.egressGuard == nil {
		return
	}
	eg := s.m.egressGuard
	if k := s.currentJWTKey(); len(k) > 0 {
		eg.AddFingerprint("jwt_key", string(k))
	}
	eg.RemoveKind("llm_api_key")
	if s.m.pg == nil {
		return
	}
	if ps, err := s.m.pg.ListProfiles(); err == nil {
		for _, p := range ps {
			if p != nil && p.APIKey != "" {
				eg.AddFingerprint("llm_api_key", p.APIKey)
			}
		}
	}
}
