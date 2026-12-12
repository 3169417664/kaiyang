两把 2048bit 公钥均在 main.js setPublicKey()：
normal: MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCCNZa8N5Su41ESvsZMDkVspW0o1uVKbz0vxFZpMnub90ORr0OChD4d1npmB9nrlr7CqX1XxsS2Mwr2LqNKv06MOvXXETdu2jfc1IdsavCXMPj4QKvuam2F/ZrVfL2D550czh0m9Xe9n1ayGaldhva2AdvtByPFgzdizmYU4bMmywIDAQAB
withdraw: MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCyJdVXw+TvnFnE2ElRmJflkFO20wSjJzS+XV887at9jTKa+EhpSg7aCNgCcFQfCEVpHVKegR4s02+4RH4q+y0gP/yIjAdyKAh16gC9NiM83WpN/PfBCOon55bIJI5G0OBi1I0el+3rpBqtRRzlRfiOXi4C6pmO0ayVmP5rVNASsQIDAQAB
固定头：Authorization=<token>、platform=web、version=1.0.0、tenantId=4、asi-uuid=UUIDv4、user_info={"version":"1.0.0","platform":"web","asiUuid":<同值>}、sign=RSA(ts)。
参照实现见脚本 117 字节 chunk + PKCS1v15 + base64 + ",".join()。