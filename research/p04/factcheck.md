# Part 4 팩트체크 (2026-11-28)

| 항목 | 장 | 결과 | 출처 |
|---|---|---|---|
| NAT GW 처리 $0.045/GB, TGW 처리 $0.02/GB (us-east-1) | ch29 | 확인 | https://aws.amazon.com/vpc/pricing/ , https://aws.amazon.com/transit-gateway/pricing/ |
| 퍼블릭 IPv4 $0.005/시간, 2024-02부터 | ch29 | 확인 | https://aws.amazon.com/blogs/aws/new-aws-public-ipv4-address-charge-public-ip-insights/ |
| TGW 할당량(AZ당 100 Gbps 등) | ch29 | 확인(기존 노트) | https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html |
| GCP Tier_1 VM당 최대 100–200 Gbps(계열별) | ch30 | 확인 | https://cloud.google.com/compute/docs/network-bandwidth |
| HA VPN 터널당 약 1–3 Gbps(250k pps, 패킷 크기 의존) | ch30 | 확인 | https://cloud.google.com/network-connectivity/docs/vpn/quotas |
| 카카오 판교 화재 재발 방지 대책(2022-12-07 if(kakao) dev 2022) | ch30, ch31 | 확인 | https://www.kakaocorp.com/page/detail/9843 , https://www.kakaocorp.com/page/detail/9900 |
| LY(LINE) Verda SRv6 DC 네트워크 공개 발표 | ch31, ch34 | 확인 | https://www.segment-routing.net/conferences/2019-09-20-SRv6-LINE-DC/ , https://speakerdeck.com/line_developers/lines-dcn-meets-srv6 , https://www.nic.ad.jp/ja/materials/iw/2021/proceedings/c7/c7-shirokura.pdf |
| Topaz: Google, 캐나다–일본, 캐나다–아시아 첫 케이블 | ch32 | 확인 | https://blog.google/intl/en-ca/company-news/technology/introducing-topaz/ |
| Apricot: Google·Meta(+NTT·Chunghwa), 일본–대만–괌–필리핀–인니–싱가포르 | ch32 | 확인 | https://engineering.fb.com/2025/10/05/connectivity/introducing-the-candle-subsea-cable-updates-to-our-asia-pacific-connectivity-projects/ |
| Bifrost: Meta·Keppel·Telin (Google 미참여) | ch32 | 확인 | 위 Meta 엔지니어링 글 |
| 2006 핑둥 지진 국내 영향(KT 케이블 다수 손상, 우회 복구) | ch32 | 수정(근거 문장 추가, 일반화 문장 완화) | https://www.mt.co.kr/article/2006122808494693371 , https://www.cnbc.com/2006/12/27/asia-is-back-online-after-quakes-but-access-is-patchy.html |
| 유지보수 협정 "출항까지 통상 24시간" | ch32 | 표현 완화 | (공개 1차 자료 미확인) |
| 링크 버짓 수치 | ch32 | 표현 유지(본문에 "간단한 예"로 명시된 개념적 계산) | — |
| DE-CIX Frankfurt 피크 "수십 Tbps" | ch33 | 수정("10 Tbps를 넘는") | https://www.de-cix.net/en/locations/frankfurt |
| DE-CIX Frankfurt 2018-04 전원 장애 | ch33 | 수정(Interxion FRA5, 약 4시간 명시) | https://labs.ripe.net/author/emileaben/does-the-internet-route-around-damage-in-2018 , https://www.capacitymedia.com/articles/3799671/DE-CIX-down-at-Frankfurt-after-power-failure-at-Interxion |
| RFC 9234 구현: "BIRD 2.0.8+, FRR 8.4+" | ch33 | 수정(BIRD 2.0.11; FRR 버전 표현 완화) — 같은 장 210행 "2.0.11"과 일치시킴 | https://bird.network.cz/pipermail/bird-users/2022-December/016431.html , https://blog.cloudflare.com/rfc9234-bgp-role-model/ |
| DNS 5초 지연(conntrack race), Weaveworks 글 | ch34 | 확인 | https://www.weave.works/blog/racy-conntrack-and-dns-lookup-timeouts |
| ANP/BANP → ClusterNetworkPolicy(v1alpha2) 통합 | ch34 | 확인 | https://network-policy-api.sigs.k8s.io/blog/2025/10/09/api-update-for-v1alpha2-clusternetworkpolicy-replaces-adminnetworkpolicy-and-baselineadminnetworkpolicy/ |
| netkit: 커널 6.7 병합, Cilium 1.16, CONFIG_NETKIT | ch35 | 확인(6.8은 본문에 "Cilium 문서 기준 권장"으로 이미 한정) | https://docs.cilium.io/en/stable/operations/system_requirements/ , https://isovalent.com/blog/post/cilium-netkit-a-new-container-networking-paradigm-for-the-ai-era/ |
| Istio 기본값: 워크로드 인증서 24h, 자체 서명 루트 10년 | ch36 | 확인(구 버전은 루트 1년이었음) | https://istio.io/latest/docs/ops/configuration/security/root-transition/ , istiod 소스 security/pkg/cmd/constants.go |
| 국내 기업 사례(배민·당근·토스 등) | ch29, ch34, ch35 | 표현 유지(본문이 이미 "공개 발표 일반화", 설정값 미기재); 토스 SLASH는 기존 노트 URL로 확인 | research/p04/ch35.md, ch36.md |
