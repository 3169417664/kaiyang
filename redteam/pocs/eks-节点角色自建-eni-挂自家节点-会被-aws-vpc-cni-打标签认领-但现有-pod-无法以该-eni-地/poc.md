结论（实测）：
1) 自建 ENI（任意 subnet、自选 SG、SourceDestCheck=false）确实能 attach 到节点，且数十秒内会被 AWS VPC CNI 打上 eks:eni:owner=amazon-vpc-cni、cluster.k8s.amazonaws.com/name、node.k8s.amazonaws.com/instance_id 三个标签（看起来「被认领」）。
2) 但该 ENI 不会立即得到 secondary IP：PrivateIpAddresses 只有主 IP，SourceDestCheck 仍 true，Description 未被 ipamd 改写为 aws-K8S-<instance>；同节点真正在用的 CNI ENI 则各有 15 个 IP（主+14 secondary）。
3) 因此已在运行的 Pod 不会拿到该 subnet 的地址；Pod 内 hostname -I / /proc/net/fib_trie 只有原 Pod IP，Pod 通常 CapEff=0（无 CAP_NET_ADMIN/NET_RAW），既不能 ip addr add 也不能伪造源地址。
4) 想真正用上必须让新 Pod 调度到该节点并从该 ENI 分 IP —— 若无 k8s RBAC（ServiceAccount 仅 system:discovery）则做不到，机理不成立。

操作与安全要点：
- 动手前先 DryRun 四件套：CreateNetworkInterface / DeleteNetworkInterface / AttachNetworkInterface / DetachNetworkInterface。若 DeleteNetworkInterface 被拒，绝不要创建（否则残留生产 ENI）。
- 不要新建 SG 来挂这个 ENI：CreateSecurityGroup 常被允许而 DeleteSecurityGroup 被拒，会留下不可删的残留 SG；改用目标 VPC 的 default SG（仅自引用入站）即可，删除 ENI 自动解除关联。
- 选与节点同 AZ 的子网，DeviceIndex 用空闲槽（先 DescribeNetworkInterfaces 看 dev0/dev1 是否已占），窗口控制在数分钟内，测完 detach+delete 并回读 NotFound + ENI 总数回到基线。
- 反空转：AWS Describe* 易触发 RequestLimitExceeded，需 sleep 1~2s 并重试。