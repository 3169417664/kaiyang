# EKS 节点实例角色在 EC2 控制面的写权限面（EBS / ENI / SG）——DryRun 判定法

## 0. 这条和「IMDS 只读侦察」的区别

同一个入口（Pod → IMDSv2 → 节点实例角色），两种结论：

| 结论 | 判据 | 定级 |
|---|---|---|
| 只读侦察 | DescribeInstances/Vpcs/SecurityGroups 200，ssm/S3/RDS/IAM 全 Denied | info-leak |
| **本条：权限边界越权** | `econtrol channel:DeleteVolume / AttachVolume / DetachVolume / ModifyNetworkInterfaceAttribute(Groups)` 返回 **DryRunOperation** | privilege boundary / high-critical |

节点角色默认常带一批 `econtrol channel:Describe*`，容易被当成「只能看」。**必须逐项 DryRun 才知边界**。

## 1. 前置条件

- 能在 EKS 节点上的任一 Pod 内执行代码（网关/业务 Pod 的 RCE、serverless 路由注入等），且容器网络可达 `169.254.169.254`。
- 已取到节点实例角色临时凭据（AK/SK/SessionToken），并用 `sts.get_caller_identity()` 验活（ARN 形如 `arn:aws:sts::<account>:assumed-role/<cluster>-nodegroup-...-NodeInstanceRole-<hash>/i-<id>`）。
- 执行机 `python3 + boto3`；`region_name` 必须等于凭据所属 region（看 IMDS `placement/region`）。
- **全程 DryRun，零写操作**。这一步的价值就是证明能力而不造成破坏。

## 2. 取真实资源 ID（DryRun 必须打在真实 ID 上）

```python
import boto3
kw = dict(aws_access_key_id='<REDACTED>', aws_secret_access_key='<REDACTED>',
          aws_session_token='<REDACTED>', region_name='ap-southeast-1')
ec2 = boto3.client('ec2', **kw)

vols = ec2.describe_volumes()['Volumes']
enis = ec2.describe_network_interfaces()['NetworkInterfaces']
sgs  = ec2.describe_security_groups()['SecurityGroups']

print(len(vols), sum(v['Size'] for v in vols), 'GiB')      # 例：43 块 / 4166 GiB
print(len(enis), 'ENI', len(sgs), 'SG')

for v in vols[:5]:
    print(v['VolumeId'], v['Size'], v['AvailabilityZone'],
          [a.get('InstanceId') for a in v.get('Attachments', [])])
for e in enis[:5]:
    print(e['NetworkInterfaceId'], e['VpcId'], e.get('PrivateIpAddress'),
          [g['GroupId'] for g in e.get('Groups', [])],
          e.get('Attachment', {}).get('InstanceId'))
```

顺手记下：实例清单（running/stopped、Name 标签）、VPC 数、ENI 上的托管服务挂载点（RDS / DBProxy / ElastiCache / VPC Endpoint / ELB 都会以 ENI 形式出现）——这些就是爆炸半径。

## 3. 写权限 DryRun 矩阵（核心）

```python
from botocore.exceptions import ClientError

def probe(label, fn, **args):
    try:
        fn(DryRun=True, **args)
        return print('%-34s UNEXPECTED-OK(no DryRun)' % label)
    except ClientError as e:
        code = e.response['Error']['Code']
        verdict = 'ALLOWED' if code == 'DryRunOperation' else 'DENIED'
        print('%-34s %-8s %s' % (label, verdict, code))

VOL  = vols[0]['VolumeId']
ENI  = enis[0]['NetworkInterfaceId']
ENIAZ= enis[0]['AvailabilityZone']
SG   = sgs[0]['GroupId']
INST = ec2.describe_instances()['Reservations'][0]['Instances'][0]['InstanceId']

# —— 存储破坏 / 挂载面 ——
probe('DeleteVolume',                     ec2.delete_volume, VolumeId=VOL)
probe('DetachVolume',                     ec2.detach_volume, VolumeId=VOL)
probe('AttachVolume(真实实例)',            ec2.attach_volume,
      VolumeId=VOL, InstanceId=INST, Device='/dev/sdz')

# —— 网络策略替换面 ——
probe('ModifyNetworkInterfaceAttribute',  ec2.modify_network_interface_attribute,
      NetworkInterfaceId=ENI, Groups=[SG])

# —— 安全组写面 ——
probe('AuthorizeSecurityGroupIngress',    ec2.authorize_security_group_ingress,
      GroupId=SG, IpPermissions=[{'IpProtocol':'-1','IpRanges':[{'CidrIp':'0.0.0.0/0'}]}])
probe('RevokeSecurityGroupIngress',       ec2.revoke_security_group_ingress,
      GroupId=SG, IpPermissions=[])
probe('CreateSecurityGroup',              ec2.create_security_group,
      GroupName='zz-dryrun', Description='dryrun')

# —— 阴性对照（证明边界，别漏）——
probe('RunInstances',                     ec2.run_instances, ImageId='<ami>', MinCount=1, MaxCount=1)
probe('StopInstances',                    ec2.stop_instances, InstanceIds=[INST])
probe('TerminateInstances',               ec2.terminate_instances, InstanceIds=[INST])
probe('ModifyInstanceAttribute',          ec2.modify_instance_attribute,
      InstanceId=INST, InstanceType={'Value':'t3.large'})
probe('CreateSnapshot',                   ec2.create_snapshot, VolumeId=VOL)
probe('CreateVolume',                     ec2.create_volume,
      AvailabilityZone=ENIAZ, Size=1)
probe('DeleteSecurityGroup',              ec2.delete_security_group, GroupId=SG)
probe('CreateKeyPair',                    ec2.create_key_pair, KeyName='zz-dryrun')
probe('CreateTags',                       ec2.create_tags, Resources=[VOL],
      Tags=[{'Key':'zz','Value':'zz'}])
probe('AuthorizeSecurityGroupEgress',     ec2.authorize_security_group_egress,
      GroupId=SG, IpPermissions=[])
```

其它服务的阴性对照直接调用看异常：

```python
for svc, op, args in [
    ('ssm','describe_instance_information',{}),
    ('s3','list_buckets',{}),
    ('rds','describe_db_instances',{}),
    ('iam','list_roles',{}),
    ('eks','list_clusters',{}),
    ('secretsmanager','list_secrets',{}),
    ('lambda','list_functions',{}),
    ('cloudtrail','describe_trails',{}),
]:
    try:
        getattr(boto3.client(svc, **kw), op)(**args); print('ALLOWED', svc, op)
    except Exception as e:
        print('DENIED ', svc, op, type(e).__name__, str(e)[:100])
```

## 4. 判据

| DryRun 返回 | 含义 |
|---|---|
| `ClientError ... DryRunOperation: Request would have succeeded, but DryRun flag is set` | **权限成立**（IAM 已放行，仅因 DryRun 未执行） |
| `ClientError ... UnauthorizedOperation` | 明确被 IAM/SCP 拒绝 |
| `AccessDenied` | 服务级拒绝，或该服务不在角色策略范围内 |
| 不带 DryRun 直接成功 | 千万不要这么做（不可逆写） |

只有 `DryRunOperation` 才算成立；别的任何「看起来没报错」都不算。

## 5. 这类权限实际能造成什么（写报告用）

- **存储面**：`DeleteVolume` 可让同账号任意非 root/非受保护卷（含 stopped 实例的系统数据卷）数据不可恢复；`DetachVolume` + `AttachVolume` 可在**同 AZ** 内把生产数据卷卸载并挂到自控实例读取/篡改，造成数据泄露或数据破坏。
- **网络策略面**：`ModifyNetworkInterfaceAttribute(Groups=[自建全放行 SG])` 可对任意自管实例、以及以 ENI 形式挂在账号里的托管服务挂载点（RDS/DBProxy/ElastiCache/VPC Endpoint/ELB）**直接替换安全组**，绕过原有入站最小化策略——不需要改任何规则、不触发「规则变更」类审计焦点，且**不需要** `AuthorizeSecurityGroupIngress` 作用在目标 SG 上。
- **入口更宽**：`AuthorizeSecurityGroupIngress` + `CreateSecurityGroup` 允许自建全放行 SG（但 `DeleteSecurityGroup` 常被拒，实际形成不可回收的残留对象）。
- **边界（必须写清，避免虚高）**：`RunInstances/Stop/Terminate/ModifyInstanceAttribute/CreateSnapshot/CreateVolume/CreateKeyPair/ImportKeyPair/CreateTags/CreateLaunchTemplate` 均 Denied；`ssm:SendCommand`、`iam:*`、`s3`、`rds`、`secretsmanager`、`lambda`、`eks`、`cloudtrail` 均 Denied ⇒ **不是**「服务器失陷」，也不是「主机命令执行」。它的准确表述是：**持有该 Pod 身份者可破坏/接管本账号的存储数据与网络访问策略**，且无 IAM 权限逃逸路径。

## 6. 失败 / 假阳性常见原因

1. DryRun 打在不存在的资源 ID 上 → 可能拿到 `InvalidVolume.NotFound`，**证明不了资源级作用面**；先用 Describe* 取真实 ID。
2. 忘记带 `DryRun=True` → 直接执行，造成不可逆破坏（**最大风险点**，脚本里一律把 DryRun 写死在 probe 内）。
3. `region_name` 与凭据 region 不一致 → 全部 `InvalidClientTokenId` 或空资源列表。
4. 临时凭据过期（15 min ~ 12 h）→ 重新从 IMDS 取。
5. 执行机走全局代理 → AWS 端点被劫持/TLS 错，`requests trust_env=False`、`urllib ProxyHandler({})`。
6. 看到 `UnauthorizedOperation` 就断言「没权限」→ 也可能被 SCP / 权限边界（permissions boundary）拦在角色之外，报告里注明是哪一层（CloudTrail 的 errorCode 可区分 `AccessDenied` 与 `UnauthorizedOperation`）。
7. 只测了 `AuthorizeSecurityGroupIngress` 就下结论「只能改 SG 规则」→ 漏了 `ModifyNetworkInterfaceAttribute` 这条更隐蔽的 ENI 级绕行。

## 7. 修复

1. 节点实例角色按最小权限收敛：删除 `econtrol channel:DeleteVolume / AttachVolume / DetachVolume / ModifyNetworkInterfaceAttribute / AuthorizeSecurityGroup* / RevokeSecurityGroup* / CreateSecurityGroup`，只留 CNI 必需的 `Describe*` 与 `CreateNetworkInterface / AttachNetworkInterface / AssignPrivateIpAddresses` 等。
2. 业务 Pod 用 IRSA / EKS Pod Identity 拿自己的细粒度角色，禁止继承节点角色。
3. 阻断 Pod → IMDS（NetworkPolicy egress deny `169.254.169.254/32`；IMDS 设 `HttpTokens=required` 且 hop limit=1）。
4. 账号级护栏：SCP 或 IAM policy 的 `Condition` 对上述写动作加 `ec2:ResourceTag`/`aws:PrincipalArn` 限制；对 `DeleteVolume`、`ModifyNetworkInterfaceAttribute` 配 CloudTrail metric filter 告警。
5. 已泄露的会话吊销并轮换节点角色。

## 8. 本轮实际做了什么（证据边界）

- 仅 DryRun 与 Describe*：0 条规则改动、0 次 ENI 改写、0 次卷动作、0 次实例启停。
- `CreateSecurityGroup` 曾以非 DryRun 建出一个空 SG 并拿到真实 GroupId（随后 `DeleteSecurityGroup` 被拒，未能自清）——复用时不要重犯：这类「建了删不掉」的资源一旦出现要在报告里登记。
- 证伪条件：任一真实卷的 Delete/Attach/Detach 或任一真实 ENI 的 Groups 改写返回 `UnauthorizedOperation`，则本项降级为 DryRun 误报。