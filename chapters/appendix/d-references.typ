#import "common.typ": *
#show: appendix.with("D")

= 참고문헌

이 부록은 본문을 쓰면서 참고한 자료를 모은 것이다. 먼저 네트워크 분야의 고전 단행본과 논문을 정리하고, 이어서 각 장의 집필 과정에서 사실 확인에 쓴 1차 자료(RFC·표준 문서, 기업 기술 블로그, 정부·기관 발표, 언론 보도)를 Part와 장 순서대로 실었다. 같은 URL이 여러 장에서 쓰인 경우 처음 등장한 장에만 적었다. 웹 자료는 2026년 11월 기준으로 확인했으며, 이후 주소가 바뀌거나 내용이 갱신될 수 있다.

#set text(8.6pt)
#set enum(spacing: 0.55em)

#show heading.where(level: 3): set block(above: 1em, below: 0.5em)

== 고전 단행본과 논문

+ W. Richard Stevens, _TCP/IP Illustrated, Volume 1: The Protocols_. Addison-Wesley, 1994 (2판: Kevin R. Fall 공저, 2011).
+ Andrew S. Tanenbaum, Nick Feamster, David J. Wetherall, _Computer Networks_, 6th ed. Pearson, 2021.
+ James F. Kurose, Keith W. Ross, _Computer Networking: A Top-Down Approach_, 8th ed. Pearson, 2021(초판 발행 2020).
+ Radia Perlman, _Interconnections: Bridges, Routers, Switches, and Internetworking Protocols_, 2nd ed. Addison-Wesley, 1999.
+ Douglas E. Comer, _Internetworking with TCP/IP, Volume 1_, 6th ed. Pearson, 2013.
+ Sam Halabi, Danny McPherson, _Internet Routing Architectures_, 2nd ed. Cisco Press, 2000.
+ Jeff Doyle, Jennifer Carroll, _Routing TCP/IP, Volume I_, 2nd ed. Cisco Press, 2005.
+ Larry L. Peterson, Bruce S. Davie, _Computer Networks: A Systems Approach_, 6th ed. Morgan Kaufmann, 2021.
+ Claude E. Shannon, "A Mathematical Theory of Communication." _Bell System Technical Journal_ 27, 1948.
+ Paul Baran, "On Distributed Communications: I. Introduction to Distributed Communications Networks." RAND Memorandum RM-3420-PR, 1964.
+ Norman Abramson, "The ALOHA System — Another Alternative for Computer Communications." AFIPS Fall Joint Computer Conference, 1970.
+ Vinton G. Cerf, Robert E. Kahn, "A Protocol for Packet Network Intercommunication." _IEEE Transactions on Communications_ 22(5), 1974.
+ Robert M. Metcalfe, David R. Boggs, "Ethernet: Distributed Packet Switching for Local Computer Networks." _Communications of the ACM_ 19(7), 1976.
+ J. H. Saltzer, D. P. Reed, D. D. Clark, "End-to-End Arguments in System Design." _ACM Transactions on Computer Systems_ 2(4), 1984.
+ Radia Perlman, "An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN." ACM SIGCOMM, 1985.
+ David D. Clark, "The Design Philosophy of the DARPA Internet Protocols." ACM SIGCOMM, 1988.
+ Van Jacobson, "Congestion Avoidance and Control." ACM SIGCOMM, 1988.
+ Mohammad Al-Fares, Alexander Loukissas, Amin Vahdat, "A Scalable, Commodity Data Center Network Architecture." ACM SIGCOMM, 2008.
+ Nick McKeown et al., "OpenFlow: Enabling Innovation in Campus Networks." _ACM SIGCOMM Computer Communication Review_ 38(2), 2008.
+ Pat Bosshart et al., "P4: Programming Protocol-Independent Packet Processors." _ACM SIGCOMM Computer Communication Review_ 44(3), 2014.
+ Arjun Singh et al., "Jupiter Rising: A Decade of Clos Topologies and Centralized Control in Google's Datacenter Network." ACM SIGCOMM, 2015.
+ Daniel E. Eisenbud et al., "Maglev: A Fast and Reliable Software Network Load Balancer." USENIX NSDI, 2016.
+ Neal Cardwell et al., "BBR: Congestion-Based Congestion Control." _ACM Queue_ 14(5), 2016.
+ Adam Langley et al., "The QUIC Transport Protocol: Design and Internet-Scale Deployment." ACM SIGCOMM, 2017.
+ Sushant Jain et al., "B4: Experience with a Globally-Deployed Software Defined WAN." ACM SIGCOMM, 2013.

#set par(justify: false)
#show heading.where(level: 2): set text(13pt)
#show heading.where(level: 3): set text(9.6pt)
#columns(2, gutter: 6mm)[
== Part 1 기초와 역사
=== 2장 ARPANET, NSFNET, 상용 인터넷의 탄생
+ Google IPv6 2026.3.28 50.10% 최초 돌파, 2026.6 약 48.7% (ISOC … #link("https://pulse.internetsociety.org/en/blog/18-years-later-ipv6-reaches-majority/")[#raw("pulse.internetsociety.org")], #link("https://blog.apnic.net/2026/04/28/google-hits-50-ipv6")[#raw("blog.apnic.net")]
+ RFC 10055/10065 2026.10 발행 (rfc-editor RSS ). #link("https://www.rfc-editor.org/rfcrss.xml")[#raw("rfc-editor.org")]

=== 5장 데이터링크와 이더넷
+ IEEE P802.3dj (200G/400G/800G/1.6T): 2026-02-03 LMSC 조건부 승인. #link("https://grouper.ieee.org/groups/802/3/email_dialog/msg01844.html")[#raw("grouper.ieee.org")], #link("https://www.itu.int/ITU-T/workprog/wp_a5_out.aspx?isn=9957")[#raw("itu.int")]
+ IEEE 802.3df-2024 (800G, 100G/레인) 2024-02 승인. #link("https://www.ieee802.org/3/df/")[#raw("ieee802.org")]
+ Ultra Ethernet Consortium 1.0 사양 2025-06 공개. #link("https://ultraethernet.org/")[#raw("ultraethernet.org")]

=== 6장 스위칭, VLAN, STP, LACP
+ IEEE 802.1Q-2022 (브리징·VLAN·MSTP 통합; 802.1D STP/RSTP 흡수). #link("https://standards.ieee.org/ieee/802.1Q/10323/")[#raw("standards.ieee.org")]
+ IEEE 802.1AX-2020 Link Aggregation (LACP, 구 802.3ad). #link("https://standards.ieee.org/ieee/802.1AX/6768/")[#raw("standards.ieee.org")]

== Part 2 고전 프로토콜
=== 기타 자료
+ Google IPv6 통계: 전 세계 네이티브 IPv6 접속 50% 첫 돌파(2026-03-28, 50… #link("https://www.google.com/ipv6/statistics.html")[#raw("google.com")], #link("https://blog.apnic.net/?p=100876")[#raw("blog.apnic.net")]
+ 한국 IPv6: 2026-10 기준 29.0%(전년 31.1%), 세계 평균 43.7% — 머니투데이 … #link("https://www.mt.co.kr/en/tech/2026/10/15/2026101510223453935")[#raw("mt.co.kr")], #link("https://pulse.internetsociety.org/en/reports/KR/")[#raw("pulse.internetsociety.org")]
+ RPKI ROA 커버리지 2025-08: IPv4 56%, IPv6 59% (IMC25 ruRPKIre… #link("https://faculty.cc.gatech.edu/~ctestart8/publications/ruRPKIready_IMC25.pdf")[#raw("faculty.cc.gatech.edu")]
+ ROV 측정 APNIC(지역별 편차 큼). #link("https://blog.apnic.net/2025/11/27/securing-indonesias-internet-roa-gains-and-the-road-to-robust-routing/")[#raw("blog.apnic.net")]

== Part 3 현대 네트워크
=== 17장 MPLS와 L3VPN
+ 국내 사례: 통신 3사 기업 VPN 공개 상품 소개 기준 일반 참조 모델로만 서술(내부 구성 없음). … #link("https://seclists.org/nanog/2026/Jul/12")[#raw("seclists.org")], #link("https://blog.apnic.net/2026/01/08/bgp-in-2025/")[#raw("blog.apnic.net")], #link("https://www.potaroo.net/ispcol/2026-01/bgp2025.pdf")[#raw("potaroo.net")]

=== 18장 Segment Routing: SR-MPLS와 SRv6
+ RFC 9855 TI-LFA, 2025-10 Proposed Standard — (WebSearch 2… #link("https://www.rfc-editor.org/rfc/rfc9855.html")[#raw("rfc-editor.org")]
+ 추가 예시: EOS SR-MPLS, FRR SRv6 L3VPN( SRv6), Junos color/au… #link("https://docs.frrouting.org/en/latest/bgp.html")[#raw("docs.frrouting.org")]

=== 19장 데이터센터 패브릭: Clos와 Spine-Leaf
+ P802.3dj — 2026-02-03 LMSC 조건부 SA 투표 승인, 2026-06-21 1차 SA… #link("https://grouper.ieee.org/groups/802/3/ballots/announce.html")[#raw("grouper.ieee.org")], #link("https://ieee802.org/3/dj/public/26_07/agenda_3dj_b_2607.pdf")[#raw("ieee802.org")], #link("https://www.ieee802.org/3/minutes/jul26/2607_3dj_closed_report.pdf")[#raw("ieee802.org")]
+ UALink 200G 1.0: 2025-04-08 발표, 최대 1,024 가속기. #link("https://www.businesswire.com/news/home/20250408050548/en/UALink-Consortium-Releases-the-Ultra-Accelerator-Link-200G-1.0-Specification")[#raw("businesswire.com")]

=== 20장 VXLAN과 BGP EVPN
+ 경로 타입 워크스루: RFC 7432 §7–8(Type 1/4, DF modulo), RFC 8584(… #link("https://docs.frrouting.org/en/latest/evpn.html")[#raw("docs.frrouting.org")]

=== 21장 SDN·OpenFlow·P4
+ (2026-11-28 WebSearch) ONOS 2.7.0 LTS(X-Wing) 2022-01, 마지… #link("https://opennetworking.org/news-and-events/blog/onos-v2-7-0-lts-release-adds-features-and-optimization-enhancements/")[#raw("opennetworking.org")], #link("https://wiki.onosproject.org/x/tAO4AQ")[#raw("wiki.onosproject.org")]
+ (2026-11-28 WebSearch) ODL Scandium(2024.09, 21번째), Titan… #link("https://pantheon.tech/blog-news/release-opendaylight-titanium/")[#raw("pantheon.tech")], #link("https://pantheon.tech/blog-news/opendaylight-vanadium-release/")[#raw("pantheon.tech")]
+ P4Runtime spec(atomicity, role, arbitration): ; PSA/PNA: … #link("https://p4.org/p4-spec/p4runtime/main/P4Runtime-Spec.html")[#raw("p4.org")], #link("https://p4.org/specs/")[#raw("p4.org")]

=== 22장 NFV와 SD-WAN
+ 국가정보원 N2SF 가이드라인: 초안 2025-01, 정식 1.0 2025-09 (C/S/O 3등급) … #link("https://www.ddaily.co.kr/page/view/2025012316455942967")[#raw("ddaily.co.kr")], #link("https://byline.network/2025/09/30-445/")[#raw("byline.network")]
+ Arista, Broadcom으로부터 VeloCloud SD-WAN 사업 인수 완료 2025-07-01… #link("https://www.arista.com/en/company/news/press-release/21646-pr-07012025")[#raw("arista.com")], #link("https://www.theregister.com/2025/07/02/arista_acquires_velocloud_from_broadcom/")[#raw("theregister.com")]

=== 23장 TLS·HTTP/2·HTTP/3·QUIC
+ RFC 9849 TLS Encrypted Client Hello (RFC Editor 표기 2026-0… #link("https://rfc-editor.org/rfc/rfc9849.html")[#raw("rfc-editor.org")], #link("https://datatracker.ietf.org/doc/rfc9849/")[#raw("datatracker.ietf.org")]

=== 24장 CDN과 Anycast
+ Cloudflare DDoS 기록: 7.3 Tbps(2025-05, Q2 보고서). #link("https://blog.cloudflare.com/defending-the-internet-how-cloudflare-blocked-a-monumental-7-3-tbps-ddos/")[#raw("blog.cloudflare.com")]
+ 11.5 Tbps(2025-09), 22.2 Tbps(2025-09), 29.7 Tbps(Q3 2025… #link("https://thehackernews.com/2025/12/record-297-tbps-ddos-attack-linked-to.html")[#raw("thehackernews.com")], #link("https://heise.de/-11107075")[#raw("heise.de")]
+ 31.4 Tbps(2025 Q4, 2026 초 보고). #link("https://www.pcgamer.com/software/security/an-unprecedented-bombardment-cloudflare-claims-a-new-world-record-for-a-31-4-tbps-ddos-botnet-attack-it-recorded-late-last-year")[#raw("pcgamer.com")]
+ Netflix Open Connect. #link("https://openconnect.netflix.com")[#raw("openconnect.netflix.com")]

== Part 4 클라우드·하이퍼스케일
=== 29장 AWS 네트워크: VPC, Transit Gateway, Nitro
+ Nitro System: AWS re:Invent 2017–2023 발표, "The Security D… #link("https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/")[#raw("docs.aws.amazon.com")]
+ TGW 할당량: VPC 어태치먼트 AZ당 최대 100 Gbps·7.5M PPS(조정 불가), Conne… #link("https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html")[#raw("docs.aws.amazon.com")]
+ DX 400 Gbps 전용 연결: 2024-07-01 발표, 일부 로케이션 —. #link("https://aws.amazon.com/about-aws/whats-new/2024/07/aws-direct-connect-native-400-gbps-dedicated-connections-select-locations/")[#raw("aws.amazon.com")]
+ DX MACsec 10/100/400G 일부 로케이션 —. #link("https://docs.aws.amazon.com/directconnect/latest/UserGuide/dedicated_connection.html")[#raw("docs.aws.amazon.com")]
+ S2S VPN Large 5 Gbps 터널(2025-11, 기존 1.25 Gbps; 가속 VPN 불가)… #link("https://aws.amazon.com/about-aws/whats-new/2025/11/aws-site-to-site-vpn-5-gbps-bandwidth-tunnels")[#raw("aws.amazon.com")], #link("https://aws.amazon.com/about-aws/whats-new/2026/05/aws-site-to-site-vpn-modify-bandwidth/")[#raw("aws.amazon.com")]
+ 요금(미국 동부 기준 대략치):, 퍼블릭 IPv4 과금(2024-02) — AWS News Blog. #link("https://aws.amazon.com/vpc/pricing/")[#raw("aws.amazon.com")], #link("https://aws.amazon.com/transit-gateway/pricing/")[#raw("aws.amazon.com")]

=== 30장 Google의 네트워크: B4, Jupiter, Andromeda
+ Falcon OCP 기여(2023-10), Intel IPU E2000 —. #link("https://cloud.google.com/blog/topics/systems/introducing-falcon-a-reliable-low-latency-hardware-transport")[#raw("cloud.google.com")]
+ Network Service Tiers —. #link("https://cloud.google.com/network-tiers/docs/overview")[#raw("cloud.google.com")]
+ Cloud NAT 포트 할당 —. #link("https://cloud.google.com/nat/docs/ports-and-addresses")[#raw("cloud.google.com")]
+ 방화벽 정책 평가 순서 —. #link("https://cloud.google.com/firewall/docs/firewall-policies-overview")[#raw("cloud.google.com")]
+ Dedicated Interconnect 토폴로지(99.9/99.99%) —. #link("https://cloud.google.com/network-connectivity/docs/interconnect/tutorials/dedicated-creating-9999-availability")[#raw("cloud.google.com")]
+ HA VPN —. #link("https://cloud.google.com/network-connectivity/docs/vpn/concepts/topologies")[#raw("cloud.google.com")]
+ GKE Dataplane V2 —. #link("https://cloud.google.com/kubernetes-engine/docs/concepts/dataplane-v2")[#raw("cloud.google.com")]
+ 리디 만타 GKE 고객 사례 —. #link("https://cloud.google.com/customers/ridimanta?hl=ko")[#raw("cloud.google.com")]

=== 31장 Azure와 Meta의 네트워크
+ Azure PIR 2023-01-25 WAN 장애(라우터 IP 변경), Azure Front Door … #link("https://azure.status.microsoft/status/history/")[#raw("azure.status.microsoft")]

=== 32장 해저케이블과 육양국
+ 국내 육양국: 부산(KT 송정 국제통신센터, SK브로드밴드, 舊세종텔레콤. #link("https://submarinenetworks.com/en/stations/asia/korea")[#raw("submarinenetworks.com")], #link("https://www.submarinenetworks.com/en/stations/asia/korea/taean")[#raw("submarinenetworks.com")], #link("https://www.datacenterdynamics.com/en/news/south-korea-announces-cable-landing-station-for-8900km-aug-east-subsea-cable/")[#raw("datacenterdynamics.com")]
+ KT CEO 부산국제통신센터 방문(2026.4). #link("https://www.asiae.co.kr/en/article/2026041209210418490")[#raw("asiae.co.kr")]
+ LG U+ 해저케이블 감시 솔루션(2024.7). #link("https://www.asiae.co.kr/en/article/2024071009051692412")[#raw("asiae.co.kr")]
+ SK브로드밴드 SJC2 개통(2025.7). #link("https://www.asiae.co.kr/en/article/2025071810111180705")[#raw("asiae.co.kr")]
+ 한일 케이블 MS·AWS 주도, LS전선 참여. #link("https://www.koreajoongangdaily.com/business/ls-cable-joins-korea-japan-submarine-cable-project-led-by-microsoft-aws/12263116")[#raw("koreajoongangdaily.com")]
+ 거제(Keoje) 육양: FLAG(FEA), TPE. KT는 부산·거제 별도 시설로 경로 이중화. 본문… #link("https://submarinenetworks.com/en/systems/asia-europe-africa/flag-fea")[#raw("submarinenetworks.com")], #link("https://en.wikipedia.org/wiki/TPE_(cable_system")[#raw("en.wikipedia.org")], #link("https://www.kedglobal.com/newsView/ked202401250010")[#raw("kedglobal.com")]
+ 새만금 육양국 착공 2027.1, 상용 2029 목표 보도. #link("https://view.asiae.co.kr/en/article/2026070913221109166")[#raw("view.asiae.co.kr")]
+ KT·KISTI 한미 400G 연구망(2026.9). #link("https://www.koreatimes.co.kr/business/companies/20260916/kt-kisti-launch-koreas-1st-400-gbps-super-fast-data-highway-to-us")[#raw("koreatimes.co.kr")]
+ 홍해 2025.9.6: SMW4·IMEWE(+FALCON GCX, 쿠웨이트 보고), Azure 05:4… #link("https://www.networkworld.com/article/4052813/red-sea-cable-cuts-trigger-latency-for-azure-cloud-services-across-asia-and-the-middle-east.html")[#raw("networkworld.com")], #link("https://fortune.com/2025/09/08/red-sea-cable-cuts-disrupt-internet-in-asia-middle-east-houthis-deny-involvement-as-microsoft-warns-of-disruption/")[#raw("fortune.com")], #link("https://gulfnews.com/technology/red-sea-cable-chaos-why-the-internet-didnt-go-dark-1.500263896")[#raw("gulfnews.com")]
+ 대만–펑후 3호 2025.2.25, Hong Tai 58, 2025.6 타이난 지법 징역 3년(전기통신… #link("https://focustaiwan.tw/society/202506120025")[#raw("focustaiwan.tw")], #link("https://www.datacenterdynamics.com/en/news/ships-captain-from-china-jailed-for-three-years-in-taiwan-over-subsea-cable-sabotage/")[#raw("datacenterdynamics.com")]
+ 발트해: 2025.1 스웨덴–라트비아(Vezhen 나포 보도), 2025.12.31 헬싱키–탈린 Fit… #link("https://www.aljazeera.com/news/2025/12/31/police-investigating-damage-to-undersea-telecom-cable-in-gulf-of-finland")[#raw("aljazeera.com")], #link("https://www.theregister.com/2026/01/02/finnish_cops_interviewing_fitburg_crew/")[#raw("theregister.com")]

=== 33장 IXP와 피어링 경제학
+ SKB–Netflix 2023-09-18 소송 취하·제휴. #link("https://www.aljazeera.com/economy/2023/9/18/south-korean-broadband-provider-announces-end-to-dispute-with-netflix")[#raw("aljazeera.com")]
+ (2020년 4Q 트래픽 5%, 청구 약 2,400만 달러). #link("https://www.theregister.com/2023/09/18/south_korean_telco_sk_broadband/")[#raw("theregister.com")]
+ 웹 자료. #link("https://nexttv.com/news/netflix-settles-network-usage-dispute-with-koreas-sk-broadband")[#raw("nexttv.com")]
+ (2020.4 소송 제기, 2021.6 1심 SKB 승). #link("https://www.kedglobal.com/newsView/ked202309180015")[#raw("kedglobal.com")]
+ SKB·넷플릭스 소송 취하·전략적 제휴 2023-09-18 발표, 조건 비공개 — , (기존 기술 정확). #link("https://about.netflix.com/ko/news/sk-telecom-sk-broadband-and-netflix-establish-strategic-partnership-to")[#raw("about.netflix.com")], #link("https://newstomato.com/ReadNews.aspx?no=1201568")[#raw("newstomato.com")]
+ 넷플릭스법 시행령: 일평균 이용자 100만 이상 & 국내 트래픽 1% 이상, 2020-12-10 시행,… #link("https://www.ddaily.co.kr/page/view/2020121009103856451")[#raw("ddaily.co.kr")], #link("https://biz.newdaily.co.kr/site/data/html/2020/12/01/2020120100128.html")[#raw("biz.newdaily.co.kr")]
+ AMS-IX 2015-05-13 루프: 약 7분 블랙홀, RS 세션 \~500/600 다운 —. #link("https://labs.ripe.net/Members/emileaben/does-the-internet-route-around-damage")[#raw("labs.ripe.net")], #link("https://archive.nanog.org/sites/default/files/Kopp_Investigation_Of_Dependencies.pdf")[#raw("archive.nanog.org")]

=== 34장 쿠버네티스 네트워킹과 CNI
+ ingress-nginx 은퇴: 2025-11-11 발표, best-effort 유지보수 2026-03… #link("https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/")[#raw("kubernetes.io")], #link("https://kubernetes.io/blog/2026/01/29/ingress-nginx-statement/")[#raw("kubernetes.io")]
+ Gateway API v1.4.0 (2025-10-06, BackendTLSPolicy 표준) — ; … #link("https://kubernetes.io/blog/2025/11/06/gateway-api-v1-4/")[#raw("kubernetes.io")], #link("https://kubernetes.io/blog/2026/04/21/gateway-api-v1-5/")[#raw("kubernetes.io")]
+ kube-proxy nftables GA 1.33 (기존 기술 정확) —. #link("https://kubernetes.io/blog/2025/02/28/nftables-kube-proxy/")[#raw("kubernetes.io")]
+ 1.33에서 ServiceCIDR/IPAddress API, trafficDistribution GA —. #link("https://kubernetes.io/blog/2025/04/23/kubernetes-v1-33-release/")[#raw("kubernetes.io")]

=== 35장 eBPF와 Cilium
+ Cilium 릴리스 일자: 1.18 = 2025-07-29, 1.19 = 2026-02-03 —. #link("https://endoflife.date/cilium")[#raw("endoflife.date")], #link("https://isovalent.com/blog/post/cilium-1-18/")[#raw("isovalent.com")], #link("https://www.infoq.com/news/2026/02/cilium-119")[#raw("infoq.com")]
+ 1.19 IPsec/WireGuard strict mode, 멀티풀 IPAM stable — InfoQ… #link("https://app.daily.dev/posts/cilium-1-19-network-policy-enhancements-multi-pool-ipam-goes-stable-ipv6-progress-and-more--zylvchpyh")[#raw("app.daily.dev")]
+ 토스 2021 인프라: Calico CNI + Istio —. #link("https://byline.network/2021/04/29-107/amp/")[#raw("byline.network")], #link("https://toss.im/slash-21")[#raw("toss.im")]

=== 36장 서비스 메시: Istio, 앰비언트, 그리고 그 너머
+ Envoy: Lyft 2016 오픈소스, CNCF graduated 2018. xDS 문서 (ADS, … #link("https://www.envoyproxy.io/docs/envoy/latest/api-docs/xds_protocol")[#raw("envoyproxy.io")]
+ Istio: 2017-05 발표(Google/IBM/Lyft), CNCF graduated 2023-07. #link("https://istio.io")[#raw("istio.io")]
+ Ambient: 발표 2022-09 (Google·Solo.io), beta 1.22 (2024-05)… #link("https://istio.io/latest/blog/2024/ambient-reaches-ga/")[#raw("istio.io")]
+ ztunnel Rust 재작성 2023. #link("https://istio.io/latest/blog/2023/rust-based-ztunnel/")[#raw("istio.io")]
+ in-pod redirection 2024. #link("https://istio.io/latest/blog/2024/inpod-traffic-redirection-ambient/")[#raw("istio.io")]
+ HBONE 15008, HTTP/2 CONNECT. #link("https://istio.io/latest/docs/ambient/architecture/hbone/")[#raw("istio.io")]
+ 사이드카 포트 15001/15006/15020/15021/15090, UID 1337. #link("https://istio.io/latest/docs/ops/deployment/application-requirements/")[#raw("istio.io")]
+ SPIFFE/SPIRE graduated 2022. #link("https://spiffe.io")[#raw("spiffe.io")]
+ Linkerd 2.0 (2018, Rust linkerd2-proxy), graduated 2021; … #link("https://buoyant.io/blog/linkerd-forging-a-path-to-sustainability")[#raw("buoyant.io")]
+ Gateway API v1.0 2023-10, v1.1 2024-05 mesh(GAMMA) Standard. #link("https://gateway-api.sigs.k8s.io")[#raw("gateway-api.sigs.k8s.io")]
+ 성능: (수치 인용 피하고 정성적으로 서술). #link("https://istio.io/latest/docs/ops/deployment/performance-and-scalability/")[#raw("istio.io")]
+ 토스 SLASH Istio 발표: (SLASH 영상) — 구체 수치 인용하지 않음. #link("https://toss.tech")[#raw("toss.tech")]
+ Istio 1.22 Delta xDS 기본 활성화(ISTIO\_DELTA\_XDS=false로 롤백) —. #link("https://istio.io/latest/news/releases/1.22.x/announcing-1.22/upgrade-notes/")[#raw("istio.io")]
+ 앰비언트 멀티클러스터: 1.27(2025-08) 알파 ; 1.28 waypoint 원격 네트워크 라우팅… #link("https://istio.io/latest/blog/2025/ambient-multicluster/")[#raw("istio.io")], #link("https://istio.io/latest/news/releases/1.28.x/announcing-1.28/change-notes/")[#raw("istio.io")], #link("https://istio.io/latest/blog/2026/ambient-multinetwork-multicluster-beta/")[#raw("istio.io")]
+ 토스 SLASH: 22 「은행 앱에도 Service Mesh 도입이 가능한가요?」 ; 23 Istio … #link("https://toss.im/slash-22/sessions/3-8")[#raw("toss.im")], #link("https://toss.im/slash-23/session-detail/A1-7")[#raw("toss.im")], #link("https://toss.im/slash-21/sessions/1-3")[#raw("toss.im")]

== Part 5 글로벌 망과 주요 기업
=== 37장 Tier-1 ISP와 트랜짓 계층
+ CAIDA AS Rank (customer cone 정의): , 2025 연례보고. #link("https://asrank.caida.org/")[#raw("asrank.caida.org")], #link("https://www.caida.org/about/annualreports/2025/")[#raw("caida.org")]
+ bgp.tools 콘 순위(AS3356 \#1). #link("https://bgp.tools/rankings/US?sort=cone")[#raw("bgp.tools")]
+ Hurricane Electric BGP toolkit. #link("https://bgp.he.net/AS1239")[#raw("bgp.he.net")], #link("https://bgp.he.net/as6461")[#raw("bgp.he.net")]
+ Cogent, T-Mobile(Sprint) 유선 사업 \$1 인수(2022 발표, 2023.5 완료),… #link("https://techblog.comsoc.org/2022/09/07/t-mobile-sells-sprint-wireline-business-to-cogent-for-1/")[#raw("techblog.comsoc.org")], #link("https://convergedigest.com/cogent-acquires-the-legacy-sprint-fiber-network/?amp=1")[#raw("convergedigest.com")]
+ AS1239. #link("https://telecomtv.com/content/access-evolution/cogent-announces-definitive-agreement-to-acquire-t-mobile-s-wireline-business-45345")[#raw("telecomtv.com")]
+ NANOG Cogent–Sprint 피어링 분쟁 토론. #link("https://mailman.nanog.org/pipermail/nanog/2022-September/220427.html")[#raw("mailman.nanog.org")]
+ DE-CIX 2026-07 월드컵 피크: FRA 19.636 Tbps, 전체 29.517 Tbps ; … #link("https://www.de-cix.net/en/about-de-cix/media/press-releases/world-cup-drives-global-de-cix-internet-traffic-to-a-new-record-high")[#raw("de-cix.net")], #link("https://www.de-cix.net/en/about-de-cix/media/press-releases/de-cix-global-data-traffic-volume-hits-record-breaking-79-exabytes-at-internet-exchanges-in-2025")[#raw("de-cix.net")]
+ AT&T–Lumen 57.5억 달러, 2026-02-02 완료, Lumen 백본 유지. #link("https://about.att.com/story/2026/att-lumen-deal-close.html")[#raw("about.att.com")], #link("https://www.fierce-network.com/broadband/atts-575b-lumen-deal-now-complete")[#raw("fierce-network.com")]
+ 서아프리카 2024-03-14: WACS·MainOne·SAT-3·ACE, 코트디부아르 해저 사면 붕괴… #link("https://www.internetsociety.org/resources/doc/2024/2024-west-africa-submarine-cable-outage-report/")[#raw("internetsociety.org")], #link("https://blog.telegeography.com/march-2024-west-africa-cable-faults")[#raw("blog.telegeography.com")], #link("https://blog.cloudflare.com/undersea-cable-failures-cause-internet-disruptions-across-africa-march-14-2024")[#raw("blog.cloudflare.com")]
+ 홍해 2024-02 Rubymar 닻. #link("https://www.nbcnews.com/news/world/undersea-cables-are-cut-suspicion-falls-russian-chinese-vessels-rcna187105")[#raw("nbcnews.com")]

=== 38장 인터넷 거버넌스: ICANN, RIR, IETF
+ ICANN 2026 라운드 신청창 2026-04-30 오픈. #link("https://www.icann.org/en/announcements/details/icann-opens-application-window-for-new-generic-top-level-domains-30-04-2026-en")[#raw("icann.org")]
+ 2026-08-12 마감, 1,600건+. #link("https://www.icann.org/en/announcements/details/icann-2026-round-closes-with-more-than-1600-new-gtld-applications-13-08-2026-en")[#raw("icann.org")]
+ 2026-10-07 공개(1,615건, 브랜드 333, 커뮤니티 16), 이의기간 2026-11-17\~… #link("https://www.icann.org/resources/press-material/release-2026-10-07-en")[#raw("icann.org")]
+ WSIS+20 결과문서 A/RES/80/173, 2025-12-17 컨센서스 채택, IGF 상설화. #link("https://www.internetsociety.org/blog/2025/12/wsis20-reaffirms-multistakeholder-governance-and-a-lasting-igf")[#raw("internetsociety.org")], #link("https://www.theregister.com/2025/12/18/wsis_20_plus_resolved/")[#raw("theregister.com")], #link("https://www.itu.int/net4/wsis/ungis/WSIS20")[#raw("itu.int")]
+ APNIC Labs(Huston) 2024년 주소 동향: 할당 약 1.2M, 이전 약 30M, 가격 2… #link("https://labs.apnic.net/presentations/store/2025-02-26-addresses-2024.pdf")[#raw("labs.apnic.net")]
+ IPv4 시장가 2025 평균 약 \$27.75(브로커 자료, 참고치). #link("https://ipv4center.com/blog/ipv4-market-report-2025")[#raw("ipv4center.com")]
+ AFRINIC 사태: 2025-06 선거 무효, 2025-09 이사 8명 선출, 법정관리 해제 신청 2… #link("https://www.theregister.com/2025/09/15/afrinic_election_called_what_next/")[#raw("theregister.com")], #link("https://www.icann.org/en/announcements/details/icann-update-on-afrinic-receiver-appointment-09-03-2025-en")[#raw("icann.org")], #link("https://www.theregister.com/2025/07/11/afrinic_election_annulled_why/")[#raw("theregister.com")]
+ KSK-2024(38696) 2025-01-11 게시, 2026-10-11 서명 전환, KSK-2017… #link("https://www.iana.org/news/2026/root-zone-begins-using-new-ksk-2026")[#raw("iana.org")], #link("https://www.iana.org/dnssec/files")[#raw("iana.org")], #link("https://www.icann.org/en/blogs/details/preparing-for-the-root-zone-ksk-rollover-what-you-need-to-know-27-07-2026-en")[#raw("icann.org")], #link("https://blog.apnic.net/2026/10/09/rolling-the-root-key-2/")[#raw("blog.apnic.net")]
+ 2026 gTLD 평가 수수료 USD 227,000. #link("https://newgtldprogram.icann.org/fr/node/235")[#raw("newgtldprogram.icann.org")], #link("https://comlaude.com/what-is-the-magic-number/")[#raw("comlaude.com")]
+ KLAYswap 2022-02-03, AS9457(드림라인), developers.kakao.com S… #link("https://medium.com/s2wblog/post-mortem-of-klayswap-incident-through-bgp-hijacking-en-3ed7e33de600")[#raw("medium.com")], #link("https://therecord.media/klayswap-crypto-users-lose-funds-after-bgp-hijack/")[#raw("therecord.media")], #link("https://m.boannews.com/html/detail.html?idx=104743")[#raw("m.boannews.com")]
+ AFRINIC: 법정관리 2026년 말까지 미종료(CIL 이의), 2026-08 Mike Silber … #link("https://afrinic.net/afrinic-member-update-organisational-stability-and-ongoing-legal-challenges")[#raw("afrinic.net")], #link("https://www.theregister.com/2026/02/10/afrinic_turnaround/")[#raw("theregister.com")], #link("https://afrinic.net/assets/pdf/financials/ar_25_afs.pdf")[#raw("afrinic.net")]

=== 39장 Cloudflare·Akamai 엣지망
+ Cloudflare 500 Tbps, 330+ cities, 125+ countries (2026). #link("https://blog.cloudflare.com/500-tbps-of-capacity/")[#raw("blog.cloudflare.com")]
+ 2025 Q4 DDoS report, 31.4 Tbps/35s, Aisuru-Kimwolf, +121%… #link("https://blog.cloudflare.com/ddos-threat-report-2025-q4/")[#raw("blog.cloudflare.com")]
+ 2025-11-18 outage (Bot Management feature file, ClickHous… #link("https://blog.cloudflare.com/18-november-2025-outage/")[#raw("blog.cloudflare.com")], #link("https://www.thousandeyes.com/blog/cloudflare-outage-analysis-november-18-2025")[#raw("thousandeyes.com")]
+ Akamai 4,200\~4,400+ PoP, Inference Cloud(2025-10-28, NVID… #link("https://www.akamai.com/newsroom/press-release/akamai-inference-cloud-transforms-ai-from-core-to-edge-with-nvidia")[#raw("akamai.com")], #link("https://www.akamai.com/us/en/resources/visualizing-akamai/")[#raw("akamai.com")]
+ Akamai Linode 인수(2022), Connected Cloud. #link("https://techradar.com/news/akamai-unveils-its-big-push-for-the-global-cloud-market")[#raw("techradar.com")]
+ Cloudflare FY2025 매출 \$2,167.9M(+29.8%). #link("https://cloudflare.net/news/news-details/2026/Cloudflare-Announces-Fourth-Quarter-and-Fiscal-Year-2025-Financial-Results/default.aspx")[#raw("cloudflare.net")]
+ Akamai FY2025 매출 \$4.208B(+5%). #link("https://www.ir.akamai.com/node/32741")[#raw("ir.akamai.com")]
+ Paul–Tyson 6,500만 동시 스트림(미국 3,800만), 6,000만 가구, 넷플릭스 자체 집… #link("https://about.netflix.com/en/news/jake-paul-vs-mike-tyson-over-108-million-live-global-viewers")[#raw("about.netflix.com")], #link("https://fortune.com/2024/11/16/jake-paul-vs-mike-tyson-boxing-match-65-million-viewers-netflix-streaming-glitches/")[#raw("fortune.com")]
+ Cloudflare 2019-07-02 WAF 정규식 장애, 27분, 트래픽 최대 82% 감소. #link("https://blog.cloudflare.com/details-of-the-cloudflare-outage-on-july-2-2019")[#raw("blog.cloudflare.com")]

=== 40장 장비 생태계: Cisco, Juniper/HPE, Arista, Nokia, Huawei
+ HPE, Juniper 인수 완료 2025-07-02, 약 140억 달러(주당 40달러 현금), 202… #link("https://www.hpe.com/us/en/newsroom/press-release/2025/07/hewlett-packard-enterprise-closes-acquisition-of-juniper-networks-to-offer-industry-leading-comprehensive-cloud-native-ai-driven-portfolio.html")[#raw("hpe.com")], #link("https://www.theregister.com/2025/07/02/hpe_closes_juniper_acquisition/")[#raw("theregister.com")]
+ Arista FY2025 매출 90.06억 달러(+28.6%), 2026 가이던스 약 112.5억 달러… #link("https://www.businesswire.com/news/home/20260212962784/en/")[#raw("businesswire.com")]
+ Cisco FY2025(2025-07-26 종료) 매출 567억 달러(+5%), 웹스케일 AI 인프라 … #link("https://investor.cisco.com/news/news-details/2025/CISCO-REPORTS-FOURTH-QUARTER-AND-FISCAL-YEAR-2025-EARNINGS/default.aspx")[#raw("investor.cisco.com")]
+ Nokia, Infinera 인수 완료 2025-02-28 (발표 2024-06, 20-F상 대가 25… #link("https://www.nokia.com/about-us/news/releases/2025/02/28/nokia-completes-acquisition-of-infinera-to-create-innovation-powerhouse-in-optical-networks-with-the-scale-to-power-the-data-center-revolution/")[#raw("nokia.com")]
+ Huawei 2025 매출 8,809억 위안(+2.2%), 순이익 680억, ICT 인프라 3,750억… #link("https://www.huawei.com/en/news/2026/3/annual-report-2025")[#raw("huawei.com")]
+ CVE-2023-20198 IOS XE Web UI 제로데이, 감염 장비 약 4만대 보고(Censys … #link("https://censys.com/cve-2023-20198-cisco-ios-xe-zeroday")[#raw("censys.com")], #link("https://unit42.paloaltonetworks.com/threat-brief-cve-2023-20198-cisco-ios-xe/")[#raw("unit42.paloaltonetworks.com")]
+ Salt Typhoon: CISA 등 공동 권고(2025-08, AA25-239A)에서 CVE-2018… #link("https://www.cisa.gov/news-events/cybersecurity-advisories/aa25-239a")[#raw("cisa.gov")]
+ CISA AA25-239A(2025-08-27) Salt Typhoon 공동 권고. #link("https://www.cisa.gov/news-events/alerts/2025/08/27/cisa-and-partners-release-joint-advisory-countering-chinese-state-sponsored-actors-compromise")[#raw("cisa.gov")], #link("https://www.ic3.gov/CSA/2025/250827.pdf")[#raw("ic3.gov")]
+ NVIDIA. #link("https://investor.nvidia.com/news/press-release-details/2025/NVIDIA-and-Nokia-to-Pioneer-the-AI-Platform-for-6G--Powering-Americas-Return-to-Telecommunications-Leadership/default.aspx")[#raw("investor.nvidia.com")]
+ RAN 상위5 96%(Dell'Oro 1Q–3Q25): ; Omdia 2025 RAN \$35bn. #link("https://www.fierce-network.com/wireless/delloro-ran-stable-late-2025")[#raw("fierce-network.com")], #link("https://www.telecomtv.com/content/the-future-of-ran/ran-market-stabilises-at-35bn-omdia-54878/")[#raw("telecomtv.com")]
+ Samsung vRAN 53,000+ 사이트(회사 주장), Vodafone 유럽. #link("https://www.samsung.com/global/business/networks/insights/blog/0107-samsung-networks-2025-highlights/")[#raw("samsung.com")], #link("https://www.rcrwireless.com/20251002/carriers/samsung-vodafone")[#raw("rcrwireless.com")]
+ Tomahawk 6 102.4T 출하 발표 2025-06-03. #link("https://www.broadcom.com/company/news/product-releases/64031")[#raw("broadcom.com")], #link("https://www.theregister.com/2025/06/04/broadcom_tomahawk_6/")[#raw("theregister.com")]
+ UEC 1.0 2025-06-11, 562쪽, 1.0.1(2025-09-05)·1.0.2(2026-01… #link("https://www.linuxfoundation.org/press/uec-launches-spec-1.0")[#raw("linuxfoundation.org")], #link("https://ultraethernet.org/specification")[#raw("ultraethernet.org")], #link("https://community.hpe.com/t5/high-performance-computing/ultra-ethernet-consortium-uec-1-0-specification-launch/td-p/7244476")[#raw("community.hpe.com")]
+ 802.11be: 2024-09 IEEE SASB 승인, 2025-07-22 발간; Wi-Fi CERT… #link("https://grouper.ieee.org/groups/802/11/Reports/tgbe_update.htm")[#raw("grouper.ieee.org")], #link("https://en.wikipedia.org/wiki/Wi-Fi_7")[#raw("en.wikipedia.org")]
+ 한국 6GHz 1.2GHz 공급 확정 2020-10-15(6월 행정예고), 아시아 최초. #link("https://www.asiae.co.kr/en/article/2020101514124154826")[#raw("asiae.co.kr")], #link("https://zdnet.co.kr/view/?no=20200625104104")[#raw("zdnet.co.kr")]

=== 41장 국내 통신3사 백본과 KIX
+ KT 2021-10-25 장애: 부산국사 라우터 교체 중 exit 누락, BGP. #link("https://zdnet.co.kr/view/?no=20211029152700")[#raw("zdnet.co.kr")], #link("https://m.boannews.com/html/detail.html?idx=102028")[#raw("m.boannews.com")], #link("https://www.etoday.co.kr/news/view/2073503")[#raw("etoday.co.kr")]
+ SKT 2025 유심 해킹: IMSI 2696만건(9.82GB), 서버 28대 악성코드 33종(BPFD… #link("https://www.ddaily.co.kr/page/view/2025070412563749518")[#raw("ddaily.co.kr")], #link("https://m.boannews.com/html/detail.html?idx=137999")[#raw("m.boannews.com")]
+ 개인정보위 과징금 1348억 원(2025-08-28). #link("https://www.mt.co.kr/tech/2025/08/28/2025082808104349505")[#raw("mt.co.kr")]
+ KIX(NIA) 공공망 연동, KINX 중립 IX 무정산. #link("https://www.kinx.net/kinxstory/?lang=en")[#raw("kinx.net")], #link("https://www.kinx.net/service/ix/?lang=en")[#raw("kinx.net")]
+ 상호접속고시 2016 개정(상호정산), 사업자 영향 분석: , ISOC IIB 2022. #link("https://www.analysysmason.com/contentassets/5b22d810cda34eec8acdb12170faa1db/analysys_mason_south_korean_interconnection_regulation_implications_2025_korean.pdf")[#raw("analysysmason.com")], #link("https://cfdev.internetsociety.org/wp-content/uploads/2022/05/IIB-South-Korea-Interconnection-Rules-2022-Korean.pdf")[#raw("cfdev.internetsociety.org")]
+ 5G SA: 주파수 재할당 조건으로 SA 사실상 의무화, SKT 임직원 1,000명 시범·VoNR 검증… #link("https://www.ddaily.co.kr/page/view/2026012811505081307")[#raw("ddaily.co.kr")], #link("https://www.newstomato.com/ReadNews.aspx?no=1286469")[#raw("newstomato.com")], #link("https://ceoscoredaily.com/page/view/2021072014065972528")[#raw("ceoscoredaily.com")]
+ 아현 화재 2018-11-24 11:14, 통신구 79m 훼손, KT 추산 469억, 1개월 요금감면·… #link("https://twig24.com/news/world/event/2018/11/25/20181125500055")[#raw("twig24.com")], #link("https://www.ajunews.com/view/20181126093254366")[#raw("ajunews.com")]
+ 넷플릭스 2020-04 채무부존재 소송, 2021-06 1심 패소, SKB 반소 2021-09, 202… #link("https://byline.network/2023/09/0918/")[#raw("byline.network")]
+ LGU+ 29만 명 유출, DDoS 1-29·2-4 5회 120분, 라우터 68개 노출, 개인정보위 과… #link("https://byline.network/2023/07/12-244/")[#raw("byline.network")], #link("https://m.boannews.com/html/detail.html?idx=113973")[#raw("m.boannews.com")], #link("https://www.inews24.com/view/1611958")[#raw("inews24.com")]

=== 42장 국내 IDC·클라우드: 네이버·KT·NHN
+ 국정자원 대전 화재 2025-09-26: UPS 리튬이온 배터리 이전 중, 384팩 소실, 2014년 … #link("https://www.mt.co.kr/policy/2025/09/28/2025092818230836209")[#raw("mt.co.kr")], #link("https://mobile.newsis.com/view/NISX20251007_0003356268")[#raw("mobile.newsis.com")], #link("https://mobile.newsis.com/view/NISX20250929_0003348602")[#raw("mobile.newsis.com")]
+ 중단 시스템 647. #link("https://mobile.newsis.com/view/NISX20251009_0003357151")[#raw("mobile.newsis.com")]
+ 복구 706/709(99.6%, 2025-12-19). #link("https://mobile.newsis.com/view/NISX20251219_0003448144")[#raw("mobile.newsis.com")]
+ G드라이브 7-1 전산실 소실, 외부 백업 없음. #link("https://www.mt.co.kr/society/2025/10/02/2025100120081626526")[#raw("mt.co.kr")]
+ AI 정부 인프라 거버넌스(2026-03). #link("https://smartcity.go.kr/wp-content/uploads/2026/03/안건2인공지능정부인프라거버넌스·혁신추진방향.pdf")[#raw("smartcity.go.kr")]
+ 네이버 각 세종(2023), 하이브리드 냉각, 2027 액침/DLC 계획. #link("https://biz.newdaily.co.kr/site/data/html/2025/10/28/2025102800058.html")[#raw("biz.newdaily.co.kr")], #link("https://www.hankyung.com/article/2025111034931")[#raw("hankyung.com")]
+ 네이버-엔비디아 GPU 6만 장, 기가와트급 AI 팩토리(2026-06). #link("https://www.newsis.com/view/NISX20260608_0003659640")[#raw("newsis.com")]
+ CSAP 등급제(상·중·하), 하등급 MS(2024-12)/구글(2025-02)/AWS(2025-04) 획득. #link("https://zdnet.co.kr/view/?no=20250402144624")[#raw("zdnet.co.kr")], #link("https://m.boannews.com/html/detail.html?idx=136733")[#raw("m.boannews.com")], #link("https://www.ddaily.co.kr/page/view/2024020815255096094")[#raw("ddaily.co.kr")]
+ 2023 부가통신사업 실태조사 AWS 이용률 60.2%, MS 24.0%. #link("https://www.ddaily.co.kr/page/view/2025020711241574100")[#raw("ddaily.co.kr")]
+ 국정자원 화재 2025-09-26 20:20 발화, 27일 18시경 완진(약 22시간), 배터리 384… #link("https://www.m-economynews.com/mobile/article.html?no=60327")[#raw("m-economynews.com")], #link("https://www.dailian.co.kr/news/view/1554707/")[#raw("dailian.co.kr")]
+ 카카오 장애 닷새 이상(최장 약 127시간, 카카오 발표 기준). #link("https://www.munhwa.com/article/11322288")[#raw("munhwa.com")]
+ AWS 2023-10 2027년까지 7조8,500억(2018–22 2조7,300억의 2.9배): , ;… #link("https://www.itworld.co.kr/article/3546287/")[#raw("itworld.co.kr")], #link("https://aws.amazon.com/ko/blogs/korea/2023-aws-korea-eis-report")[#raw("aws.amazon.com")], #link("https://www.newsis.com/view/NISX20251029_0003381896")[#raw("newsis.com")], #link("https://m.etnews.com/20251029000381")[#raw("m.etnews.com")]
+ 엔비디아 GPU 26만 장(2025-10-31 APEC CEO 서밋), 정부·삼성·SK·현대차 각 5만… #link("https://www.inews24.com/view/1901966")[#raw("inews24.com")], #link("https://mobile.newsis.com/view/NISX20251031_0003384671")[#raw("mobile.newsis.com")], #link("https://www.etnews.com/20251031000349")[#raw("etnews.com")]

=== 43장 중국·유럽 망 주권과 지정학
+ 2024-12-25 Eagle S, Estlink 2 + 통신 4회선: , 사고 가능성 보도. #link("https://www.idr.ro/publicatii/Codreanu_PB76_EN.pdf")[#raw("idr.ro")], #link("https://www.aljazeera.com/news/2025/3/10/as-undersea-cables-break-down-proving-sabotage-a-difficult-task")[#raw("aljazeera.com")]
+ 대만 2025-01-03 Shunxin-39, 2025-02-25 Hongtai. #link("https://www.taipeitimes.com/News/front/archives/2025/01/19/2003830459")[#raw("taipeitimes.com")], #link("https://www.nottingham.ac.uk/research/groups/taiwan-research-hub/documents/threats-to-critical-undersea-infrastructure-in-the-baltic-sea-and-the-taiwan-strait.pdf")[#raw("nottingham.ac.uk")]
+ Recorded Future 2025 보고서. #link("https://go.recordedfuture.com/hubfs/reports/ta-2025-0717.pdf")[#raw("go.recordedfuture.com")]
+ FBI 80개국+200개 미국 기관. #link("https://www.nextgov.com/cybersecurity/2025/08/salt-typhoon-hackers-targeted-over-80-nations-fbi-says/407719")[#raw("nextgov.com")], #link("https://www.theregister.com/2025/08/28/china_salt_typhoon_alert/")[#raw("theregister.com")]
+ AWS European Sovereign Cloud 정식 출시 2026-01(브란덴부르크, 78억 유로… #link("https://press.aboutamazon.com/2026/1/aws-launches-aws-european-sovereign-cloud-and-announces-expansion-across-europe")[#raw("press.aboutamazon.com")], #link("https://www.datacenterdynamics.com/en/news/aws-european-sovereign-cloud-now-generally-available/")[#raw("datacenterdynamics.com")]
+ 독일 화웨이: 코어 2026 말, 관리시스템 핵심 기능 2029 말(BMI). #link("https://www.bmi.bund.de/SharedDocs/pressemitteilungen/EN/2024/07/5g-en.html")[#raw("bmi.bund.de")]
+ GFW 443 RST 2025-08-20 00:34–01:48 베이징 시각. #link("https://gfw.report/blog/gfw_unconditional_rst_20250820/en")[#raw("gfw.report")]
+ Rip and replace 30.8억 달러, FY2025 NDAA 2024-12-23 서명. #link("https://www.rcrwireless.com/20241218/policy/rip-and-replace-funding")[#raw("rcrwireless.com")]
+ Eagle S 헬싱키 지방법원 2025-10-03 관할 없음 기각, 이후 항소법원 번복 보도(날짜 미확인). #link("https://www.ejiltalk.org/anchoring-criminal-jurisdiction-at-sea-the-helsinki-district-courts-eagle-s-judgement-and-its-impact-for-the-protection-of-submarine-cables-and-pipelines/")[#raw("ejiltalk.org")], #link("https://yle.fi/a/74-20243196")[#raw("yle.fi")]
+ DNS4EU 2025-06-09 공개 서비스 개시. #link("https://joindns4.eu/learn/dns4eu-public-service-launched")[#raw("joindns4.eu")]

== Part 6 국내 엔터프라이즈·기관 망
=== 44장 금융권 망분리와 전자금융감독규정
+ 금융위원회, 「금융분야 망분리 개선 로드맵」 보도자료(2024-08-13). #link("https://fsc.go.kr/no010101/82885")[#raw("fsc.go.kr")]
+ 금융위원회 보도자료(생성형AI 혁신금융서비스 지정·절차 간소화, 169건 지정·45건 출시 언급). #link("https://fsc.go.kr/no010101/86712")[#raw("fsc.go.kr")]
+ CEO스코어데일리, 「생성형 AI 활용한 혁신적인 금융서비스 제공 본격화」(2024-12): (신청 1… #link("https://www.ceoscoredaily.com/page/view/2024120910410158099")[#raw("ceoscoredaily.com")]
+ 법률신문, 망분리 규제 개선 관련 기사. #link("https://www.lawtimes.co.kr/news/articleView.html?idxno=229255")[#raw("lawtimes.co.kr")], #link("https://www.lawtimes.co.kr/news/articleView.html?idxno=220412")[#raw("lawtimes.co.kr")]
+ 삼정KPMG, 「2025년 국내 디지털금융 주요 이슈」(2025-03). #link("https://assets.kpmg.com/content/dam/kpmg/kr/pdf/2025/business-focus/삼정KPMG-2025년-국내-디지털금융-주요-이슈_20250314.pdf")[#raw("assets.kpmg.com")]
+ 국가법령정보센터, 전자금융감독규정(제15조 해킹 등 방지대책, 제14조의2 클라우드컴퓨팅서비스 이용절차 등). #link("https://www.law.go.kr/행정규칙/전자금융감독규정")[#raw("law.go.kr")]
+ 전자금융거래법 제21조(안전성의 확보의무). #link("https://www.law.go.kr/법령/전자금융거래법")[#raw("law.go.kr")]
+ 금융위원회 보도자료(2026-04-15 정례회의, 생성형AI 모델 변경 서면확인 절차, 경미·보통·상당… #link("https://www.fsc.go.kr/no010101/86712")[#raw("fsc.go.kr")]
+ \[검증 2026-11\] 「금융전산 보안강화 종합대책」 발표일 2013-07-11, 망분리 일정(전산센터… #link("https://fsc.go.kr/no010101/70771")[#raw("fsc.go.kr")], #link("https://koreascience.or.kr/article/JAKO201622341790858.pdf")[#raw("koreascience.or.kr")], #link("https://www.ddaily.co.kr/page/view/2014010308240727578")[#raw("ddaily.co.kr")], #link("https://m.seoul.co.kr/news/2013/07/11/20130711800070")[#raw("m.seoul.co.kr")]

=== 45장 은행 망 참조 아키텍처: 계정계·정보계·대외계·인터넷망
+ 금융위원회 보도자료(망분리 개선 로드맵 2024.8, 시행세칙 개정 2026.1). #link("https://www.fsc.go.kr/no010101/86080")[#raw("fsc.go.kr")]
+ 금융보안원 클라우드 이용 가이드. #link("https://www.fsec.or.kr")[#raw("fsec.or.kr")]
+ 2011.4.12 농협: 서버 587대 중 273대 장애, IBM 협력업체 직원 노트북 경유, 검찰 북… #link("https://www.koreajoongangdaily.com/korea/cyberattack-on-nonghyup-bank-traced-to-north/11354989")[#raw("koreajoongangdaily.com")], #link("https://www.khan.co.kr/article/201104190253475")[#raw("khan.co.kr")], #link("https://m.boannews.com/html/detail.html?idx=29192")[#raw("m.boannews.com")]
+ 2013 3·20: 6개사 3만2천여 대, PMS 통해 유포·MBR 파괴, 2013.4.10 합동대응팀… #link("https://m.boannews.com/html/detail.html?idx=82165")[#raw("m.boannews.com")], #link("https://www.journalist.or.kr/m/m_article.html?no=30829")[#raw("journalist.or.kr")], #link("https://sgsg.hankyung.com/article/2013032966281")[#raw("sgsg.hankyung.com")]
+ 2014.1 카드3사: KCB 파견 직원(FDS 개발) USB 반출, 1억400만 건(중복 포함 1억5… #link("https://m.seoul.co.kr/news/2014/01/08/20140108500034")[#raw("m.seoul.co.kr")], #link("https://m.etnews.com/201401190171")[#raw("m.etnews.com")], #link("https://fsc.go.kr/no010101/70982")[#raw("fsc.go.kr")]
+ 2022.10.15 판교 SK C&C: 전기실 배터리 발화, 카카오 금융계열사 DR센터 가동으로 거래 … #link("https://www.newsis.com/view/NISX20221019_0002053127")[#raw("newsis.com")], #link("https://m.boannews.com/html/detail.html?idx=110696")[#raw("m.boannews.com")]
+ 제23조 복구목표시간 3시간: 업계 해석 보도(현행 조문 직접 확인 못함): ; 2025 개정 DR 의… #link("https://www.ddaily.co.kr/page/view/2016100707061405305")[#raw("ddaily.co.kr")], #link("https://www.it-server-room.com/2025%EB%85%84-%EC%A0%84%EC%9E%90%EA%B8%88%EC%9C%B5%EA%B0%90%EB%8F%85%EA%B7%9C%EC%A0%95-%EB%8C%80%ED%8F%AD-%EA%B0%9C%EC%A0%95-%EC%A3%BC%EC%9A%94%EB%B3%80%EA%B2%BD%EC%82%AC%ED%95%AD/")[#raw("it-server-room.com")]

=== 46장 금융결제원·VAN·대외기관 연동
+ 금융위원회 보도자료(2025.11, 오픈뱅킹·마이데이터 영업점 확대, 이용기관 138개사, 마이데이터 … #link("https://www.fsc.go.kr/no010101/85688")[#raw("fsc.go.kr")]
+ 금융결제원 공동망 소개. #link("https://www.kftc.or.kr")[#raw("kftc.or.kr")]
+ 오픈뱅킹 포털. #link("https://www.openbanking.or.kr")[#raw("openbanking.or.kr")]
+ 마이데이터 종합포털(기술 가이드라인, 표준 API). #link("https://www.mydatacenter.or.kr")[#raw("mydatacenter.or.kr")]
+ 한국은행 BOK-Wire+. #link("https://www.bok.or.kr")[#raw("bok.or.kr")]
+ SWIFT Customer Security Programme. #link("https://www.swift.com/myswift/customer-security-programme-csp")[#raw("swift.com")]
+ 전자금융감독규정. #link("https://www.law.go.kr")[#raw("law.go.kr")]
+ 방글라데시 중앙은행 사건(2016.2, \$81M). #link("https://en.wikipedia.org/wiki/Bangladesh_Bank_robbery")[#raw("en.wikipedia.org")], #link("https://fortune.com/2016/05/09/bangladesh-swift-bank-heist/")[#raw("fortune.com")]
+ KT 아현지사 화재(2018.11.24, 카드결제 장애, 자영업자 약 17만 추산). #link("https://www.etnews.com/20181124000025")[#raw("etnews.com")], #link("https://news.mtn.co.kr/news-detail/2018112512353995850")[#raw("news.mtn.co.kr")]
+ (2026-11 검토) 마이데이터 이용자 '25.5월말 약 1억6,531만(금융위): — 본문 2025… #link("https://fsc.go.kr/po010102/84780")[#raw("fsc.go.kr")]
+ 확장 절(기관 매트릭스, 존 트래픽 매트릭스, 회선 이중화 L0–L4, 전환 체크리스트, ISO 200… #link("https://www.swift.com/standards/iso-20022")[#raw("swift.com")]

=== 47장 대기업 그룹망과 글로벌 법인 연결(SD-WAN)
+ Bird & Bird, China network connection and VPN. #link("https://www.twobirds.com/en/insights/2020/china/network-connection-and-vpn")[#raw("twobirds.com")]
+ AllBright Law, 중국 VPN 규제 해설. #link("https://www.allbrightlaw.com/EN/10475/6408019c394498c4.aspx")[#raw("allbrightlaw.com")]
+ law.asia, VPN compliance in China. #link("https://law.asia/vpn-compliance-china/")[#raw("law.asia")]
+ PEN America (MIIT 외국기업 영향 없음 발언 보도). #link("https://pen.org/?p=134371")[#raw("pen.org")]
+ Chambers TMT 2026 China (2024.3 국경간 데이터 흐름 규정). #link("https://chambers.com/practice-guides/guides/tmt-2026/china/trends-and-developments")[#raw("chambers.com")]
+ Chambers Cybersecurity 2025 China. #link("https://practiceguides.chambers.com/practice-guides/cybersecurity-2025/china")[#raw("practiceguides.chambers.com")]
+ Light Reading, SD-WAN in China. #link("https://www.lightreading.com/carrier-sdn/sd-wan/teridion-takes-its-sd-wan-service-to-china/d/d-id/755097")[#raw("lightreading.com")]
+ RFC 4364 BGP/MPLS IP VPNs. #link("https://www.rfc-editor.org/rfc/rfc4364")[#raw("rfc-editor.org")]
+ EU 한국 GDPR 적정성 결정(2021). #link("https://commission.europa.eu/law/law-topic/data-protection/international-dimension-data-protection/adequacy-decisions_en")[#raw("commission.europa.eu")]
+ CERT-In Directions 2022. #link("https://www.cert-in.org.in/Directions70B.jsp")[#raw("cert-in.org.in")]
+ NIS2. #link("https://digital-strategy.ec.europa.eu/en/policies/nis2-directive")[#raw("digital-strategy.ec.europa.eu")]
+ CERT-In 2022 directions (6h 보고, 180일 로그, 2022.6.27 시행). #link("https://linklaters.com/insights/blogs/digilinks/2022/may/india-new-and-onerous-cyber-security-framework-and-breach-reporting-obligations")[#raw("linklaters.com")], #link("https://www.nishithdesai.com/generateHTML/5507/4")[#raw("nishithdesai.com")]
+ NIS2 제23조 24h/72h/1개월. #link("https://www.springlex.eu/en/packages/nis2/nis2-directive/article-23/")[#raw("springlex.eu")], #link("https://enisa.europa.eu/topics/cybersecurity-education/awareness-campaigns/network-and-information-systems-directive-2-nis2/files/enisa_nis2_infogr05_incident-reporting.pdf")[#raw("enisa.europa.eu")]
+ IEC 62443 zones & conduits (일반 참조). #link("https://www.isa.org/standards-and-publications/isa-standards/isa-iec-62443-series-of-standards")[#raw("isa.org")]
+ MIIT 2017.1 「인터넷 접속 서비스 시장 정리·규범화 통지」(2018.3까지 캠페인, 무허가 국… #link("https://www.chinalawtranslate.com/miit-notice-on-cleaning-up-and-regulating-the-internet-access-service-market/")[#raw("chinalawtranslate.com")], #link("https://www.caixinglobal.com/2017-01-25/beijing-says-multinationals-need-not-fear-vpn-crackdown-101048967.html")[#raw("caixinglobal.com")]
+ 중국 「국경 간 데이터 흐름 촉진 및 규범 규정」(CAC, 2024.3.22 시행, 10만 명 미만 비… #link("https://www.hoganlovells.com/en/publications/china-finalizes-its-provisions-to-promote-and-regulate-cross-border-data-transfers")[#raw("hoganlovells.com")], #link("https://cms.law/en/chn/legal-updates/china-relaxes-cross-border-data-transfer-rules-with-new-provisions")[#raw("cms.law")]

=== 48장 공공기관 망분리와 N²SF(국가망보안체계)
+ 보안뉴스, 국정원 N2SF 가이드라인 정식판 공개(2025.9). #link("https://m.boannews.com/html/detail.html?idx=139553")[#raw("m.boannews.com")]
+ 보안뉴스, 국정원 국가망보안체계 정책·가이드라인 발표. #link("https://m.boannews.com/html/detail.html?idx=135736")[#raw("m.boannews.com")]
+ 보안뉴스, 통제항목 고도화 관련 보도. #link("https://m.boannews.com/html/detail.html?idx=138716")[#raw("m.boannews.com")]
+ 디지털데일리, N2SF와 제로트러스트 '오버레이'. #link("https://www.ddaily.co.kr/page/view/2025020610304925889")[#raw("ddaily.co.kr")]
+ 디지털데일리, N2SF 시대 NAC(2026.5). #link("https://www.ddaily.co.kr/page/view/2026051810001774732")[#raw("ddaily.co.kr")]
+ 다음/콘퍼런스, 공공 망보안 체계 19년 만에 변화. #link("https://v.daum.net/v/20250228170142330")[#raw("v.daum.net")]
+ 전자신문, 국가망보안체계 시대 개막. #link("https://www.etnews.com/20250130000072")[#raw("etnews.com")]
+ 이글루코퍼레이션, N2SF란 무엇인가. #link("https://www.igloo.co.kr/security-information/")[#raw("igloo.co.kr")]
+ 바이라인네트워크 2026 보도. #link("https://byline.network/2026/04/2-407/")[#raw("byline.network")]
+ 디지털데일리, 실증 45억원 투입. #link("https://www.ddaily.co.kr/page/view/2025061311320783811")[#raw("ddaily.co.kr")]
+ 디지털데일리, C·S·O 실증사업 가속(2026.3). #link("https://www.ddaily.co.kr/page/view/2026030609563895169")[#raw("ddaily.co.kr")]
+ 디지털데일리, 국가망보안체계 위험관리(2025.10). #link("https://www.ddaily.co.kr/page/view/2025101613000519879")[#raw("ddaily.co.kr")]
+ 바이라인, KISA N2SF 실증 사례집(2026.4). #link("https://byline.network/2026/04/13-653/")[#raw("byline.network")]
+ 바이라인, KISA "N2SF 실제 적용 단계로"(2026.3). #link("https://byline.network/2026/03/16-630/")[#raw("byline.network")]
+ KISA 공지. #link("https://www.kisa.or.kr/20604/form?postSeq=23171")[#raw("kisa.or.kr")]
+ 뉴시스, 18년 만에 공공망 분리 규제 개선(2024.9). #link("https://www.newsis.com/view/NISX20240911_0002884654")[#raw("newsis.com")]
+ 바이라인, C·S·O 3등급 차등(2024.9). #link("https://byline.network/2024/09/240911_003/")[#raw("byline.network")]
+ 보안뉴스, 망분리 도입 경과(2006 의무화·2007 지침). #link("https://m.boannews.com/html/detail.html?idx=131149")[#raw("m.boannews.com")]
+ 보안뉴스, 2008 가이드·2010 자료전송 가이드 경과. #link("https://m.boannews.com/html/detail.html?idx=135396")[#raw("m.boannews.com")]
+ 보안뉴스, 지자체 망분리 ISP. #link("https://m.boannews.com/html/detail.html?idx=87948")[#raw("m.boannews.com")]

=== 49장 국가정보통신망·행정망, 장애 사례와 교훈
+ 보안뉴스, 라우터 포트 이상·해킹 징후 없음. #link("https://m.boannews.com/html/detail.html?idx=124129")[#raw("m.boannews.com")]
+ 디지털데일리, 라우터 포트 불량 결론. #link("https://www.ddaily.co.kr/page/view/2023112615421232385")[#raw("ddaily.co.kr")]
+ 바이라인네트워크, L4가 100%는 아니었다. #link("https://byline.network/2023/11/1126_001/")[#raw("byline.network")]
+ 뉴시스, 행안부 장애원인 발표(2023.11.25). #link("https://www.newsis.com/view/NISX20231125_0002534888")[#raw("newsis.com")]
+ 보안뉴스, 업데이트 문제 분석. #link("https://m.boannews.com/html/detail.html?idx=123937")[#raw("m.boannews.com")]
+ 서울신문, 노후 L4 스위치. #link("https://m.seoul.co.kr/news/2023/11/21/20231121005005")[#raw("m.seoul.co.kr")]
+ 뉴시스, 감사원 감사결과(관제 실패·노후장비, 2025.9). #link("https://www.newsis.com/view/NISX20250929_0003348545")[#raw("newsis.com")]
+ 뉴시스, 647개 시스템 중단. #link("https://mobile.newsis.com/view/NISX20250927_0003346588")[#raw("mobile.newsis.com")]
+ 뉴시스, UPS 배터리 이전 작업 중 발생. #link("https://mobile.newsis.com/view/NISX20250927_0003346531")[#raw("mobile.newsis.com")]
+ 뉴시스, 전소 96개 대구 이전 4주 소요. #link("https://www.newsis.com/view/NISX20250929_0003348746")[#raw("newsis.com")]
+ 디지털데일리, 재해복구 구멍. #link("https://www.ddaily.co.kr/page/view/2025092811110573158")[#raw("ddaily.co.kr")]
+ 디지털데일리, 551개 순차 재가동. #link("https://www.ddaily.co.kr/page/view/2025092809083708809")[#raw("ddaily.co.kr")]
+ 뉴시스, 647. #link("https://www.newsis.com/view/NISX20251009_0003357151")[#raw("newsis.com")]
+ 경향신문, 709개 전면 정상화(2025.12.30)·19명 송치. #link("https://www.khan.co.kr/article/202512301118001")[#raw("khan.co.kr")]
+ 보안뉴스, 정부 발표에도 찜찜. #link("https://m.boannews.com/html/detail.html?idx=124273")[#raw("m.boannews.com")]
+ 데일리안, 네트워크 장비 불량(대전–광주 연결 라우터 포트 언급). #link("https://dailian.co.kr/news/view/1299452/")[#raw("dailian.co.kr")]
+ 뉴시스, 1등급 약 250개 이중화 예산 우선(2025.9). #link("https://www.newsis.com/view/NISX20250928_0003346852")[#raw("newsis.com")]
+ 파이낸셜뉴스, A1 1시간 복구·대전 A1·A2 2028년 이중화(2026.10.2). #link("https://www.fnnews.com/news/202610020952345754")[#raw("fnnews.com")]
+ 디지털데일리, 1만5000여개 A1–A4 재분류(A2 3–12h, A3 1–5일, A4 3주). #link("https://www.ddaily.co.kr/page/view/2026100215444741131")[#raw("ddaily.co.kr")]
+ ZDNet Korea, 중요 13개 DR 우선·121개 공주 실시간 복제·대전 2030 폐쇄. #link("https://zdnet.co.kr/view/?no=20261002104418")[#raw("zdnet.co.kr")]
+ 경향신문(2026.10.2). #link("https://khan.co.kr/article/202610021119001")[#raw("khan.co.kr")]
+ 디지털데일리, 공공 DR 2,523억·ISP 1–5차(2026.4.1). #link("https://www.ddaily.co.kr/page/view/2026040113430479429")[#raw("ddaily.co.kr")]
+ 전자신문: , 이슈분석. #link("https://m.etnews.com/20181125000047")[#raw("m.etnews.com")]
+ 다음/연합(진화·복구). #link("https://v.daum.net/v/20181124184045767")[#raw("v.daum.net")]
+ 내사 종결(원인 불명, 2019.4.30). #link("https://www.newsis.com/view/NISX20190430_0000636906")[#raw("newsis.com")], #link("https://v.daum.net/v/20190430105132359")[#raw("v.daum.net")]
+ 과기정통부 통신재난 대책(2018.12.27, D급 점검·우회로·500m 미만 소화설비·로밍). #link("https://zdnet.co.kr/view/?no=20181227173838")[#raw("zdnet.co.kr")], #link("https://newstomato.com/ReadNews.aspx?no=866467")[#raw("newstomato.com")], #link("https://www.inews24.com/view/1147960")[#raw("inews24.com")]
+ 방송통신발전기본법 개정. #link("https://m.boannews.com/html/detail.html?idx=97973")[#raw("m.boannews.com")]

=== 50장 제로트러스트 가이드라인 2.0과 전환 사례
+ 디지털데일리, 가이드라인 2.0 공개(2024.12). #link("https://www.ddaily.co.kr/page/view/2024120314433218979")[#raw("ddaily.co.kr")]
+ 보안뉴스, 과기정통부 2.0 발표. #link("https://m.boannews.com/html/detail.html?idx=134858")[#raw("m.boannews.com")]
+ 바이라인네트워크, 단계별 성숙도·도입절차. #link("https://byline.network/2024/12/3-220/")[#raw("byline.network")]
+ 보안뉴스, K-제로트러스트 공공·금융 첫 도입 사례. #link("https://m.boannews.com/html/detail.html?idx=135108")[#raw("m.boannews.com")]
+ 디지털데일리, 2025 성숙도 검증 과제. #link("https://www.ddaily.co.kr/page/view/2025041010521601311")[#raw("ddaily.co.kr")]
+ 뉴시스, 가이드라인 1.0(2023.7). #link("https://www.newsis.com/view/NISX20230709_0002369273")[#raw("newsis.com")]
+ 바이라인네트워크, 1.0 해설. #link("https://byline.network/2023/07/0707_005")[#raw("byline.network")]
+ 보안뉴스, 2024 제로트러스트 리포트(예산 42억, 6개 컨소시엄). #link("https://m.boannews.com/html/detail.html?idx=126189")[#raw("m.boannews.com")]
+ NIST SP 800-207. #link("https://csrc.nist.gov/pubs/sp/800/207/final")[#raw("csrc.nist.gov")]
+ CISA Zero Trust Maturity Model 2.0. #link("https://www.cisa.gov/zero-trust-maturity-model")[#raw("cisa.gov")]
+ KISA. #link("https://www.kisa.or.kr")[#raw("kisa.or.kr")]
+ 디지털데일리 PDP 해설. #link("https://www.ddaily.co.kr/page/view/2024122711272067258")[#raw("ddaily.co.kr")]
+ NIST SP 1800-35. #link("https://www.nccoe.nist.gov/projects/implementing-zero-trust-architecture")[#raw("nccoe.nist.gov")]
+ 전자신문 , 데일리시큐 , 디지털타임스 , 데이터넷. #link("https://www.etnews.com/20241203000309")[#raw("etnews.com")], #link("https://www.dailysecu.com/news/articleView.html?idxno=161767")[#raw("dailysecu.com")], #link("https://www.dt.co.kr/contents.html?article_no=2024120302109931092007")[#raw("dt.co.kr")], #link("https://www.datanet.co.kr/news/articleView.html?idxno=198216")[#raw("datanet.co.kr")]
+ "6개 요소+2개 교차기능, 52개 세부 역량": 블로그 요약 — 원문 미대조. #link("https://gracefullight.dev/pe/sec/zero-trust-maturity-model/")[#raw("gracefullight.dev")]

== Part 7 네트워크 보안
=== 51장 위협 모델과 Kill Chain/ATT&CK
+ Shostack, Threat Modeling Manifesto. #link("https://www.threatmodelingmanifesto.org/")[#raw("threatmodelingmanifesto.org")]
+ Lockheed Martin Cyber Kill Chain. #link("https://www.lockheedmartin.com/en-us/capabilities/cyber/cyber-kill-chain.html")[#raw("lockheedmartin.com")]
+ MITRE ATT&CK. #link("https://attack.mitre.org/")[#raw("attack.mitre.org")]
+ MITRE D3FEND. #link("https://d3fend.mitre.org/")[#raw("d3fend.mitre.org")]
+ CTID Threat-Informed Defense. #link("https://ctid.mitre.org/")[#raw("ctid.mitre.org")]
+ Bianco, Pyramid of Pain. #link("https://detect-respond.blogspot.com/2013/03/the-pyramid-of-pain.html")[#raw("detect-respond.blogspot.com")]
+ CISA BOD 23-02. #link("https://www.cisa.gov/news-events/directives/bod-23-02")[#raw("cisa.gov")]
+ CISA AA24-038A Volt Typhoon (2024-02-07). #link("https://www.cisa.gov/news-events/cybersecurity-advisories/aa24-038a")[#raw("cisa.gov")]
+ NSA 보도자료 AA25-239A. #link("https://www.nsa.gov/Press-Room/Press-Releases-Statements/Press-Release-View/Article/4287371/")[#raw("nsa.gov")]
+ MITRE ATT&CK v18 (2025-10-28) 변경: Detection Strategies/An… #link("https://attack.mitre.org/resources/updates/updates-october-2025/")[#raw("attack.mitre.org")]
+ SecurityWeek, ATT&CK v18. #link("https://www.securityweek.com/mitre-unveils-attck-v18-with-updates-to-detections-mobile-ics/")[#raw("securityweek.com")]

=== 52장 방화벽·IPS·WAF
+ nftables wiki. #link("https://wiki.nftables.org/")[#raw("wiki.nftables.org")]
+ Suricata docs. #link("https://docs.suricata.io/")[#raw("docs.suricata.io")]
+ OWASP CRS v4. #link("https://coreruleset.org/")[#raw("coreruleset.org")]
+ OWASP API Security Top 10 2023. #link("https://owasp.org/API-Security/")[#raw("owasp.org")]
+ CISA KEV. #link("https://www.cisa.gov/known-exploited-vulnerabilities-catalog")[#raw("cisa.gov")]
+ CRS 4.0.0 출시(2024-02-14/15). #link("https://github.com/coreruleset/coreruleset/releases/tag/v4.0.0")[#raw("github.com")], #link("https://groups.google.com/a/owasp.org/g/modsecurity-core-rule-set-project/c/bBzgZKuv_Uw")[#raw("groups.google.com")]
+ ModSecurity Trustwave. #link("https://owasp.org/www-project-modsecurity/tab_cves")[#raw("owasp.org")], #link("https://coreruleset.org/20240115/welcome-the-newest-addition-to-the-owasp-family-modsecurity/")[#raw("coreruleset.org")]
+ 금융분야 망분리 개선 로드맵(2024-08-13, 금융위). #link("https://www.fsc.go.kr/po010101/82885")[#raw("fsc.go.kr")]
+ CISA ED 25-03, Cisco ASA CVE-2025-20333/20362 (2025-09-25). #link("https://www.cisa.gov/news-events/directives/ed-25-03-identify-and-mitigate-potential-compromise-cisco-devices")[#raw("cisa.gov")]
+ go-ftw 테스트 형식. #link("https://github.com/coreruleset/go-ftw")[#raw("github.com")]

=== 53장 VPN: IPsec·WireGuard
+ strongSwan 6.0 ML-KEM. #link("https://strongswan.org/blog/")[#raw("strongswan.org")]
+ WireGuard whitepaper. #link("https://www.wireguard.com/papers/wireguard.pdf")[#raw("wireguard.com")]
+ Rosenpass. #link("https://rosenpass.eu/")[#raw("rosenpass.eu")]
+ CISA ED 24-01 (Ivanti). #link("https://www.cisa.gov/news-events/directives/ed-24-01")[#raw("cisa.gov")]
+ draft-ietf-ipsecme-ikev2-mlkem: -03(2025-09) 확인, RFC 번호 미확인. #link("https://datatracker.ietf.org/doc/html/draft-ietf-ipsecme-ikev2-mlkem-03")[#raw("datatracker.ietf.org")]
+ ED 25-03 후속 이행 지침(2025-11-12). #link("https://www.helpnetsecurity.com/2025/11/13/cisa-directive-cve-2025-20333-cve-2025-20362/")[#raw("helpnetsecurity.com")]
+ ED 24-01 보충 지침(장비 분리 요구, 2024-02). #link("https://www.cisa.gov/news-events/directives/supplemental-direction-v1-ed-24-01-mitigate-ivanti-connect-secure-and-ivanti-policy-secure")[#raw("cisa.gov")]

=== 54장 PKI·TLS 1.3·포스트양자암호(ML-KEM)
+ CA/B Forum Ballot SC-081. #link("https://cabforum.org/2025/04/11/ballot-sc081v3/")[#raw("cabforum.org")]
+ Let's Encrypt OCSP 종료. #link("https://letsencrypt.org/2024/12/05/ending-ocsp/")[#raw("letsencrypt.org")]
+ Chrome ML-KEM. #link("https://security.googleblog.com/2024/09/a-new-path-for-kyber-on-web.html")[#raw("security.googleblog.com")]
+ KpqC 최종 선정(2025.1). #link("https://kpqc.or.kr/")[#raw("kpqc.or.kr")]
+ Cloudflare PQ 2025 (2025.3, 35%+ 비봇 트래픽). #link("https://blog.cloudflare.com/pq-2025")[#raw("blog.cloudflare.com")]
+ Cloudflare 2025 Year in Review: 사람 트래픽 52% PQ (2025.12). #link("https://www.infoq.com/news/2025/12/cloudflare-2025-ai-bots")[#raw("infoq.com")], #link("https://radar.cloudflare.com/post-quantum")[#raw("radar.cloudflare.com")]
+ Let's Encrypt OCSP 종료(2025.8.6). #link("https://letsencrypt.org/2025/08/06/ocsp-service-has-reached-end-of-life")[#raw("letsencrypt.org")]
+ Let's Encrypt 첫 6일 인증서(2025.2). #link("https://letsencrypt.org/2025/02/20/first-short-lived-cert-issued/")[#raw("letsencrypt.org")]
+ Let's Encrypt 6일·IP 인증서 GA(2026.1.15, 160시간). #link("https://letsencrypt.org/2026/01/15/6day-and-ip-general-availability")[#raw("letsencrypt.org")]
+ NIST HQC 선정(2025.3.11). #link("https://www.nist.gov/news-events/news/2025/03/nist-selects-hqc-fifth-algorithm-post-quantum-encryption")[#raw("nist.gov")]
+ FIPS 206 FN-DSA 초안 승인 절차(2025.8) — 최종 확정 여부 미확인. #link("https://www.digicert.com/blog/quantum-ready-fndsa-nears-draft-approval-from-nist")[#raw("digicert.com")]
+ Firefox 132 기본 X25519MLKEM768(HTTP/3는 135). #link("https://firefox-admin-docs.mozilla.org/reference/policies/postquantumkeyagreementenabled/")[#raw("firefox-admin-docs.mozilla.org")]
+ Apple iOS 26 하이브리드 TLS. #link("https://support.apple.com/en-gb/122756")[#raw("support.apple.com")]

=== 55장 DDoS와 스크러빙
+ Cloudflare DDoS threat reports 2025. #link("https://blog.cloudflare.com/tag/ddos-reports/")[#raw("blog.cloudflare.com")]
+ CVE-2023-44487 Rapid Reset. #link("https://cloud.google.com/blog/products/identity-security/how-it-works-the-novel-http2-rapid-reset-ddos-attack")[#raw("cloud.google.com")]
+ MadeYouReset CVE-2025-8671. #link("https://kb.cert.org/vuls/id/767506")[#raw("kb.cert.org")]
+ Cloudflare Aisuru 29.7 Tbps(2025-10-31, 69초, 카펫 폭격, 초당 약 … #link("https://www.cloudflare.com/threat-intelligence/research/report/aisuru-botnet")[#raw("cloudflare.com")]
+ 31.4 Tbps / 2억 rps, Aisuru/Kimwolf, Android TV. #link("https://www.bleepingcomputer.com/news/security/aisuru-botnet-sets-new-record-with-314-tbps-ddos-attack/")[#raw("bleepingcomputer.com")]
+ Azure 15.72 Tbps(Aisuru). #link("https://www.securityweek.com/aisuru-botnet-powers-record-ddos-attack-peaking-at-29-tbps/")[#raw("securityweek.com")]
+ Cloudflare 2026 Q3: 1 Tbps 초과 251건, 96% 10분 미만, 98% 1 Gbp… #link("https://blog.cloudflare.com/ddos-threat-report-2026-q3/")[#raw("blog.cloudflare.com")]
+ 증폭 계수: CISA TA14-017A. #link("https://www.cisa.gov/news-events/alerts/2014/01/17/udp-based-amplification-attacks")[#raw("cisa.gov")]

=== 56장 DNS·BGP 보안(DNSSEC, RPKI)
+ ICANN Root KSK rollover. #link("https://www.icann.org/resources/pages/ksk-rollover")[#raw("icann.org")]
+ MANRS. #link("https://manrs.org/")[#raw("manrs.org")]
+ 웹 자료. #link("https://www.icann.org/en/announcements/details/icann-reports-root-zone-ksk-rollover-completed-as-planned-15-10-2026-en")[#raw("icann.org")]
+ 웹 자료. #link("https://www.icann.org/kskroll")[#raw("icann.org")]
+ 웹 자료. #link("https://blog.cloudflare.com/root-ksk-2024-rollover/")[#raw("blog.cloudflare.com")]
+ 웹 자료. #link("https://datatracker.ietf.org/doc/draft-ietf-sidrops-aspa-verification/")[#raw("datatracker.ietf.org")]
+ 웹 자료. #link("https://datatracker.ietf.org/doc/html/draft-ietf-sidrops-aspa-profile-31")[#raw("datatracker.ietf.org")]

=== 57장 제로트러스트·SASE·SSE
+ KISA OT 제로트러스트 안내서(2025-12). #link("https://m.boannews.com/html/detail.html?idx=141111")[#raw("m.boannews.com")]
+ NIST SP 1800-35 최종본 2025-06-10. #link("https://csrc.nist.gov/pubs/sp/1800/35/final")[#raw("csrc.nist.gov")], #link("https://www.nccoe.nist.gov/news-insights/nist-publishes-final-special-publication-1800-35-implementing-zero-trust-architecture")[#raw("nccoe.nist.gov")]
+ OpenID SSF 1.0·CAEP 1.0·RISC 1.0 최종 승인(2025-09). #link("https://openid.net/press-release-openid-foundation-finalizes-global-standards-for-real-time-identity-security/")[#raw("openid.net")]
+ SET RFC 8417, 푸시 RFC 8935, 폴링 RFC 8936; SPIFFE/SPIRE ; Is… #link("https://spiffe.io/docs/")[#raw("spiffe.io")], #link("https://istio.io/latest/docs/reference/config/security/")[#raw("istio.io")]

=== 58장 NDR·SIEM·SOAR
+ Zeek docs. #link("https://docs.zeek.org/")[#raw("docs.zeek.org")]
+ JA4+. #link("https://github.com/FoxIO-LLC/ja4")[#raw("github.com")]
+ Sigma. #link("https://github.com/SigmaHQ/sigma")[#raw("github.com")]
+ OCSF. #link("https://schema.ocsf.io/")[#raw("schema.ocsf.io")]
+ RITA. #link("https://github.com/activecm/rita")[#raw("github.com")]
+ Zeek 8.0 LTS 공개(2025-08), 9.0 LTS 예정(2026-08). #link("https://zeek.org/category/8-0/")[#raw("zeek.org")], #link("https://community.zeek.org/t/introducing-zeek-8-2/7992")[#raw("community.zeek.org")], #link("https://zeek.org/get-zeek/")[#raw("zeek.org")]
+ JA4 BSD 3-Clause, 나머지 JA4+ FoxIO License 1.1. #link("https://github.com/FoxIO-LLC/ja4/blob/main/License%20FAQ.md")[#raw("github.com")], #link("https://zeek.org/2026/01/how-to-use-ja4-network-fingerprints-in-zeek/")[#raw("zeek.org")]
+ OCSF 릴리스(v1.9.0, 2026-08) ; Security Hub OCSF 1.6. #link("https://github.com/ocsf/ocsf-schema/releases")[#raw("github.com")], #link("https://docs.aws.amazon.com/securityhub/latest/userguide/securityhub-ocsf.html")[#raw("docs.aws.amazon.com")]
+ 정보통신망법 침해사고 24시간 신고(2024-08-14 시행) ; 2026 개정안. #link("https://m.boannews.com/html/detail.html?idx=132012")[#raw("m.boannews.com")], #link("https://www.ddaily.co.kr/page/view/2026032415460428717")[#raw("ddaily.co.kr")]
+ sigma-cli ; Suricata 규칙 키워드. #link("https://github.com/SigmaHQ/sigma-cli")[#raw("github.com")]

=== 59장 OT/ICS 망 보안
+ Dragos FrostyGoop (2024.7). #link("https://www.dragos.com/")[#raw("dragos.com")]
+ MITRE ATT&CK for ICS. #link("https://attack.mitre.org/matrices/ics/")[#raw("attack.mitre.org")]
+ Dragos FrostyGoop 보고(2024.7): 2024.1.22–23 리비우 지역난방, 600여… #link("https://www.dragos.com/?p=32541")[#raw("dragos.com")], #link("https://www.securityweek.com/frostygoop-ics-malware-left-ukrainian-citys-residents-without-heating/")[#raw("securityweek.com")]
+ 초기 접근 2023.4 MikroTik 라우터(우크라이나 CSSC, Security Affairs 보도). #link("https://securityaffairs.com/166087/malware/frostygoop-ics-malware-modbus.html")[#raw("securityaffairs.com")]
+ CISA AA23-335A CyberAv3ngers / Unitronics (2023.12.1, Ali… #link("https://www.cisa.gov/news-events/cybersecurity-advisories/aa23-335a")[#raw("cisa.gov")]
+ EU CRA 보고 의무 2026.9.11, 본 의무 2027.12.11. #link("https://digital-strategy.ec.europa.eu/en/policies/cra-reporting")[#raw("digital-strategy.ec.europa.eu")], #link("https://commission.europa.eu/news-and-media/news/safer-and-more-secure-digital-products-2026-09-11_en")[#raw("commission.europa.eu")], #link("https://ncsc.gov.ie/cra/")[#raw("ncsc.gov.ie")]
+ CISA ICSNPP Zeek 파서. #link("https://github.com/cisagov/ICSNPP")[#raw("github.com")]
+ Suricata Modbus/DNP3/ENIP 키워드. #link("https://docs.suricata.io/en/latest/rules/modbus-keyword.html")[#raw("docs.suricata.io")], #link("https://docs.suricata.io/en/latest/rules/dnp3-keywords.html")[#raw("docs.suricata.io")]
+ ESET Industroyer2 (2022.4). #link("https://www.welivesecurity.com/2022/04/12/industroyer2-industroyer-reloaded/")[#raw("welivesecurity.com")]

=== 60장 침해 사례 분석(공급망, 통신사 침해 등)
+ Mandiant 3CX analysis (2023.4). #link("https://cloud.google.com/blog/topics/threat-intelligence/3cx-software-supply-chain-compromise")[#raw("cloud.google.com")]
+ SKT 최종 조사 결과(과기정통부 2025.7.4). #link("https://heraldk.com/2025/07/03/")[#raw("heraldk.com")]
+ KT/LGU+ 최종 결과(2025.12.29). #link("https://www.newsis.com/view/NISX20251229_0003457704")[#raw("newsis.com")], #link("https://m.boannews.com/html/detail.html?idx=141219")[#raw("m.boannews.com")]
+ 개인정보위 SKT 과징금 1,347억 9,100만 원·과태료 960만 원(2025.8.27 의결), 2… #link("https://www.newsis.com/view/NISX20250828_0003306783")[#raw("newsis.com")], #link("https://byline.network/2025/08/28-507/")[#raw("byline.network")], #link("https://m.etnews.com/20250828000254")[#raw("m.etnews.com")]
+ SKT 과징금 취소 소송 보도(2026.1). #link("https://www.khan.co.kr/article/202601191837001/")[#raw("khan.co.kr")]
+ KT·LGU+ 최종 결과(2025.12.29): 2만 2,227명 IMSI·IMEI·번호 유출, 368… #link("https://mobile.newsis.com/view/NISX20251229_0003457704")[#raw("mobile.newsis.com")], #link("https://www.newsis.com/view/NISX20251229_0003458268")[#raw("newsis.com")], #link("https://www.dailian.co.kr/news/view/1569739")[#raw("dailian.co.kr")]
+ CrowdStrike PIR (2024.7): ; Microsoft 850만 대 추산. #link("https://www.crowdstrike.com/falcon-content-update-remediation-and-guidance-hub/")[#raw("crowdstrike.com")], #link("https://blogs.microsoft.com/blog/2024/07/20/helping-our-customers-through-the-crowdstrike-outage/")[#raw("blogs.microsoft.com")]
+ Mandiant UNC5537 Snowflake (2024.6). #link("https://cloud.google.com/blog/topics/threat-intelligence/unc5537-snowflake-data-theft-extortion")[#raw("cloud.google.com")]
+ CISA XZ Utils 경고 (2024.3.29). #link("https://www.cisa.gov/news-events/alerts/2024/03/29/reported-supply-chain-compromise-affecting-xz-utils-data-compression-library-cve-2024-3094")[#raw("cisa.gov")]

== Part 8 AI와 네트워크 보안
=== 61장 AI 데이터센터 네트워크: InfiniBand, RoCEv2, Ultra Ethernet
+ 웹 자료. #link("https://phoronix.com/news/Ultra-Ethernet-1.0-UEC")[#raw("phoronix.com")], #link("https://heise.de/-10449943")[#raw("heise.de")]
+ 웹 자료. #link("https://ualinkconsortium.org/wp-content/uploads/2025/04/UALink-1.0-White_Paper_FINAL.pdf")[#raw("ualinkconsortium.org")], #link("https://www.theregister.com/2025/04/08/ualink_200g_version_1/")[#raw("theregister.com")]
+ 검증(2026-11-28): NVLink 5 GPU당 양방향 1.8 TB/s(18링크×100 GB/s)… #link("https://docs.nvidia.com/multi-node-nvlink-systems/multi-node-tuning-guide/overview.html")[#raw("docs.nvidia.com")], #link("https://developer.nvidia.com/blog/nvidia-gb200-nvl72-delivers-trillion-parameter-llm-training-and-real-time-inference/")[#raw("developer.nvidia.com")]
+ 검증: Meta SIGCOMM 2024 "RDMA over Ethernet for Distributed… #link("https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf")[#raw("engineering.fb.com")], #link("https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/")[#raw("engineering.fb.com")]
+ 검증: UET 하위 계층 SES/PDS/CMS/TSS, PDS 모드 RUD/ROD/RUDI/UUD, 사… #link("https://arxiv.org/html/2508.08906v1")[#raw("arxiv.org")], #link("https://ultraethernet.org/wp-content/uploads/sites/20/2026/07/UE-Specification-1.0.3-release-notes-.pdf")[#raw("ultraethernet.org")]

=== 62장 ML 기반 트래픽 분석·이상 탐지
+ 웹 자료. #link("https://fastly.com/blog/a-first-look-at-chromes-tls-clienthello-permutation-in-the-wild")[#raw("fastly.com")]
+ 웹 자료. #link("https://stamus-networks.com/blog/ja3-fingerprints-fade-browsers-embrace-tls-extension-randomization")[#raw("stamus-networks.com")]
+ 웹 자료. #link("https://blog.cloudflare.com/ja4-signals/")[#raw("blog.cloudflare.com")]
+ 웹 자료. #link("https://lirias.kuleuven.be/retrieve/713070")[#raw("lirias.kuleuven.be")]
+ Liu, Engelen et al. CNS 2022 재현 데이터셋. #link("https://www.github.com/GintsEngelen/CNS2022_Code")[#raw("github.com")]
+ Lanvin et al. CRiSIS 2022. #link("https://hal.archives-ouvertes.fr/hal-03775466")[#raw("hal.archives-ouvertes.fr")]
+ 웹 자료. #link("https://groups.google.com/a/chromium.org/g/blink-dev/c/bYZK81WxYBo")[#raw("groups.google.com")]
+ Arp et al. 확인: USENIX Security 2022 pp.3971–3988, 10대 함정,… #link("https://www.usenix.org/conference/usenixsecurity22/presentation/arp")[#raw("usenix.org")]
+ Kitsune 확인: Mirsky, Doitshman, Elovici, Shabtai, NDSS 201… #link("https://arxiv.org/abs/1802.09089")[#raw("arxiv.org")]

=== 63장 LLM 서비스 아키텍처 보안: 게이트웨이, 프롬프트 인젝션, 데이터 유출
+ 출처. #link("https://genai.owasp.org/llm-top-10/")[#raw("genai.owasp.org")], #link("https://www.hackerone.com/ai/owasp-top-10-llms-2025")[#raw("hackerone.com")]
+ 웹 자료. #link("https://www.invicti.com/blog/web-security/owasp-top-10-risks-llm-security-2025")[#raw("invicti.com")]
+ 출처. #link("https://thehackernews.com/2025/06/zero-click-ai-vulnerability-exposes.html")[#raw("thehackernews.com")]
+ 웹 자료. #link("https://www.darkreading.com/application-security/researchers-detail-zero-click-copilot-exploit-echoleak")[#raw("darkreading.com")]
+ 웹 자료. #link("https://www.securityweek.com/echoleak-ai-attack-enabled-theft-of-sensitive-data-via-microsoft-365-copilot/")[#raw("securityweek.com")]
+ 웹 자료. #link("https://outpost24.com/blog/owasp-top-10-llm-risks-explained/")[#raw("outpost24.com")]
+ 웹 자료. #link("https://genai.owasp.org/home/resources/owasp-genai-llm-top-10-2026/")[#raw("genai.owasp.org")]
+ 웹 자료. #link("https://genai.owasp.org/2026/09/01/owasp-genai-security-project-unveils-2026-top-10-for-llm-applications-new-agent-control-standard-and-sponsors-as-community-tops-30000-members/")[#raw("genai.owasp.org")]
+ 웹 자료. #link("https://cloudsecurityalliance.org/articles/the-owasp-top-10-for-llm-applications-2026-what-changed-and-why-it-matters")[#raw("cloudsecurityalliance.org")]

=== 64장 에이전트 통신 보안: MCP·A2A, 툴 권한, egress 통제
+ MCP 인가 스펙 2025-11-25: MCP 서버=OAuth 2.1 리소스 서버, 클라이언트=OAut… #link("https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization")[#raw("modelcontextprotocol.io")]
+ 2025-11-25 changelog: URL mode elicitation, experimental … #link("https://modelcontextprotocol.io/specification/2025-11-25/changelog")[#raw("modelcontextprotocol.io")]
+ Invariant Labs, Tool Poisoning Attacks, 2025-04-01. #link("https://invariantlabs.ai/blog/mcp-security-notification")[#raw("invariantlabs.ai")]
+ CyberArk, "Poison everywhere" (full-schema poisoning, rug… #link("https://www.cyberark.com/resources/threat-research-blog/poison-everywhere-no-output-from-your-mcp-server-is-safe")[#raw("cyberark.com")]
+ A2A: Google 2025-04 공개, 2025-06 Linux Foundation 기증. Agen… #link("https://aaif.io/blog/a2a-v1-0-a-builder-s-guide-part-1-discovery-tasks-and-clients")[#raw("aaif.io")]
+ 웹 자료. #link("https://modelcontextprotocol.io/specification/latest/basic/transports/streamable-http")[#raw("modelcontextprotocol.io")], #link("https://github.com/modelcontextprotocol/typescript-sdk/pull/1205")[#raw("github.com")]
+ 웹 자료. #link("https://modelcontextprotocol.io/specification/2026-07-28/changelog")[#raw("modelcontextprotocol.io")], #link("https://blog.modelcontextprotocol.io/posts/2026-07-28/")[#raw("blog.modelcontextprotocol.io")], #link("https://ssojet.com/blog/mcp-authorization-spec-2026-07-28-what-changed")[#raw("ssojet.com")]
+ 웹 자료. #link("https://aaif.io/blog/a2a-v1-0-a-builder-s-guide-part-2-migration-security-and-production")[#raw("aaif.io")]

=== 65장 AI 에이전트 기반 공격: 아키텍처와 공개 사례
+ 웹 자료. #link("https://assets.anthropic.com/m/ec212e6566a0d47/original/Disrupting-the-first-reported-AI-orchestrated-cyber-espionage-campaign.pdf")[#raw("assets.anthropic.com")]
+ 웹 자료. #link("https://attack.mitre.org/campaigns/C0062/")[#raw("attack.mitre.org")]
+ 웹 자료. #link("https://www.theregister.com/2025/11/13/chinese_spies_claude_attacks/")[#raw("theregister.com")]
+ 웹 자료. #link("https://www.bleepingcomputer.com/news/security/anthropic-claims-of-claude-ai-automated-cyberattacks-met-with-doubt/")[#raw("bleepingcomputer.com")]
+ 웹 자료. #link("https://www.anthropic.com/news/detecting-countering-misuse-aug-2025")[#raw("anthropic.com")]
+ 웹 자료. #link("https://thehackernews.com/2025/08/anthropic-disrupts-ai-powered.html")[#raw("thehackernews.com")]
+ 웹 자료. #link("https://cloud.google.com/blog/topics/threat-intelligence/threat-actor-usage-of-ai-tools")[#raw("cloud.google.com")]
+ 웹 자료. #link("https://openai.com/global-affairs/disrupting-malicious-uses-of-ai-october-2025/")[#raw("openai.com")]
+ 웹 자료. #link("https://openai.com/index/disrupting-malicious-uses-of-ai-phishing-and-scripting-support")[#raw("openai.com")]
+ 웹 자료. #link("https://microsoft.com/en-us/security/blog/2025/09/24/ai-vs-ai-detecting-an-ai-obfuscated-phishing-campaign")[#raw("microsoft.com")]
+ 웹 자료. #link("https://darpa.mil/news/2025/aixcc-results")[#raw("darpa.mil")]
+ 웹 자료. #link("https://blog.trailofbits.com/2025/08/07/aixcc-finals-tale-of-the-tape/")[#raw("blog.trailofbits.com")]
+ 웹 자료. #link("https://therecord.media/google-big-sleep-ai-tool-found-bug")[#raw("therecord.media")]
+ 웹 자료. #link("https://www.securityweek.com/google-says-ai-agent-thwarted-exploitation-of-critical-vulnerability/")[#raw("securityweek.com")]
+ Anthropic 공지 : 2025-09 중순 탐지, 약 30개 표적·소수 성공, 캠페인의 80–90%… #link("https://www.anthropic.com/news/disrupting-AI-espionage")[#raw("anthropic.com")]
+ DARPA : 합성 취약점 63개(70에서 정정) 중 54개 발견(86%), 43개 패치, 실제 취약점… #link("https://www.darpa.mil/news/2025/aixcc-results")[#raw("darpa.mil")]

=== 66장 에이전틱 SOC와 자율 방어 아키텍처
+ 웹 자료. #link("https://www.linuxfoundation.org/press/open-cybersecurity-schema-framework-ocsf-joins-the-linux-foundation-to-optimize-critical-security-data")[#raw("linuxfoundation.org")]
+ 웹 자료. #link("https://aws.amazon.com/blogs/opensource/ocsf-joins-the-linux-foundation-accelerating-the-standardization-of-cybersecurity-data")[#raw("aws.amazon.com")]
+ 웹 자료. #link("https://www.microsoft.com/en-us/security/blog/2025/03/24/microsoft-unveils-microsoft-security-copilot-agents-and-new-protections-for-ai/")[#raw("microsoft.com")]
+ 웹 자료. #link("https://techcommunity.microsoft.com/blog/MicrosoftDefenderforOffice365Blog/microsoft-ignite-2025-transforming-phishing-response-with-agentic-innovation/4470791")[#raw("techcommunity.microsoft.com")]
+ 웹 자료. #link("https://cloud.google.com/blog/products/identity-security/the-dawn-of-agentic-ai-in-security-operations-at-rsac-2025")[#raw("cloud.google.com")]
+ 웹 자료. #link("https://cloud.google.com/solutions/agentic-soc")[#raw("cloud.google.com")]
+ 웹 자료. #link("https://www.elastic.co/resources/security/report/2025-state-of-the-soc-survey")[#raw("elastic.co")]
+ 웹 자료. #link("https://www.elastic.co/resources/security/report/sans-soc-survey-insights-2026")[#raw("elastic.co")]
+ NIST SP 800-61 Rev.3 최종본 2025-04-03 공개, Rev.2(2012) 대체, C… #link("https://csrc.nist.gov/pubs/sp/800/61/r3/final")[#raw("csrc.nist.gov")], #link("https://www.nist.gov/news-events/news/2025/04/nist-revises-sp-800-61-incident-response-recommendations-and-considerations")[#raw("nist.gov")]

=== 67장 AI 거버넌스·규제: EU AI Act와 국내 AI 기본법
+ Digital Omnibus on AI: 집행위 제안 2025-11-19 (Euronews ). #link("https://www.euronews.com/2025/11/19/european-commission-delays-full-implementation-of-ai-act-to-2027")[#raw("euronews.com")]
+ 잠정 합의: 독립형 고위험 2027-12-02, 제품 내장형 2028-08-02 (CMS ; Gibso… #link("https://cms.law/en/gbr/publication/The-EU-s-Digital-Omnibus-on-AI-What-the-Provisional-Agreement-Really-Changes")[#raw("cms.law")], #link("https://www.gibsondunn.com/eu-ai-act-omnibus-agreement")[#raw("gibsondunn.com")]
+ 한국 AI 기본법: 2024-12-26 국회 통과, 2025-01-21 공포, 2026-01-22 시행… #link("https://biz.sbs.co.kr/amp/article/20000271710")[#raw("biz.sbs.co.kr")], #link("https://www.lawtimes.co.kr/news/articleView.html?idxno=211326")[#raw("lawtimes.co.kr")], #link("https://www.daeryunlaw.com/newsletter/news/246")[#raw("daeryunlaw.com")]
+ 과태료 최대 3,000만원(표시의무 위반 등) (Daum/뉴스 ). #link("https://v.daum.net/v/XUC3EF6FCu")[#raw("v.daum.net")]
+ 웹 자료. #link("https://www.whitecase.com/insight-alert/eu-ai-omnibus-enters-force-amending-ai-act")[#raw("whitecase.com")], #link("https://cdp.cooley.com/digital-ai-omnibus-delays-key-deadlines-introduces-new-rules/")[#raw("cdp.cooley.com")], #link("https://www.lewissilkin.com/insights/2026/07/27/the-digital-omnibus-on-ai-enters-into-force-today")[#raw("lewissilkin.com")], #link("https://www.orrick.com/en/Insights/2026/07/EU-AI-Act-Update-Digital-Omnibus-Finalizes-8-Compliance-Changes")[#raw("orrick.com")]
+ 한국: 과태료 계도기간 "최소 1년 이상"(머니투데이 2025-12-31 ). 2026-01 법 개정 … #link("https://www.mt.co.kr/tech/2025/12/31/2025123009504430416")[#raw("mt.co.kr")], #link("https://www.ddaily.co.kr/page/view/2026071414510894297")[#raw("ddaily.co.kr")]

== Part 9 미래 네트워크
=== 68장 6G와 AI-네이티브 RAN
+ Rel-20: 5G-Advanced + 6G 스터디. RAN1 스터디 2025Q3–2027Q1, RAN… #link("https://www.ericsson.com/en/blog/2026/6/6g-standardization-key-milestones-and-ran-decisions")[#raw("ericsson.com")]
+ Rel-21 타임라인 2026-06 싱가포르 총회에서 합의, 6G WI 2027-03 승인 예정, Re… #link("https://www.qualcomm.com/news/onq/2026/06/6g-standardization-release-21-milestones")[#raw("qualcomm.com")]
+ 국내: 차세대 네트워크(6G) 산업 기술개발사업 예타 통과 4,407.3억(2024–2028), 5분야… #link("https://m.boannews.com/html/detail.html?idx=121246")[#raw("m.boannews.com")], #link("https://www.ddaily.co.kr/page/view/2023110114071294130")[#raw("ddaily.co.kr")]

=== 69장 LEO 위성 인터넷
+ Starlink 가입자 약 1,030만(2026-03-31, SpaceX S-1 보도), 2026Q2 … #link("https://247wallst.com/investing/2026/08/21/elon-musk-starlink-now-has-11k-satellites-in-orbit-amazon-hasnt-even-cracked-1000/")[#raw("247wallst.com")]
+ 한국: 2025-05 공급계약 승인, 2025-12-04 서비스 개시, 리셀러 SK텔링크·KT SAT. #link("https://www.koreatimes.co.kr/business/companies/20251205/starlink-service-expands-among-korean-shippers-airlines")[#raw("koreatimes.co.kr")]
+ Starlink: 2026-10-30 기준 발사 약 13,060 / 궤도 약 11,190 (제3자 추정… #link("https://www.highspeedinternet.com/resources/how-many-starlink-satellites-are-in-orbit-october-30-2026")[#raw("highspeedinternet.com")], #link("https://247wallst.com/investing/2026/06/09/starlink-now-reaches-more-people-than-live-in-china-and-india-combined-and-its-still-just-getting-started/")[#raw("247wallst.com")]
+ Amazon Leo: 2026-07 약 396기 배치 발표 ; FCC 2026-06 절반(1,616기)… #link("https://lightreading.com/satellite/amazon-leo-still-tracking-for-2026-service-launch-as-satellite-production-ramps")[#raw("lightreading.com")], #link("https://docs.fcc.gov/public/attachments/DA-26-553A1.pdf")[#raw("docs.fcc.gov")], #link("https://www.rvmobileinternet.com/amazon-leo-gets-fcc-deadline-extension-with-a-catch/")[#raw("rvmobileinternet.com")]
+ 3GPP Rel-19 재생형 페이로드(gNB on board), Rel-17/18은 투명형. #link("https://www.ericsson.com/en/blog/2024/10/ntn-payload-architecture")[#raw("ericsson.com")], #link("https://www.3gpp.org/technologies/deep-dive/ntn-overview")[#raw("3gpp.org")]
+ FCC 2026-05-12 SpaceX의 EchoStar 약 65 MHz(AWS-4 40, H 10, … #link("https://www.telecompetitor.com/fcc-approves-att-and-starlink-purchases-of-echostar-spectrum/")[#raw("telecompetitor.com")], #link("https://www.satellitetoday.com/connectivity/2026/10/07/fcc-grants-spacex-approval-for-15000-direct-to-device-satellites/")[#raw("satellitetoday.com")]

=== 70장 양자 네트워크·QKD와 PQC 전환
+ NIST IR 8547: 2030 이후 deprecated, 2035 이후 disallowed(RSA/… #link("https://postquantum.com/security-pqc/nist-ir-8547-final/")[#raw("postquantum.com")]
+ NIST IR 8547 최종본: NIST CSRC 뉴스 2026-10-27 게시 확인 (본문 세부 수치… #link("https://csrc.nist.gov/News/2026")[#raw("csrc.nist.gov")]
+ OpenSSH 9.0(2022-04) sntrup761x25519-sha512 기본, 9.9 mlkem… #link("https://www.openssh.com/pq.html")[#raw("openssh.com")], #link("https://www.openssh.com/txt/release-10.0")[#raw("openssh.com")]
+ OpenSSL 3.5(2025-04) 기본 그룹 X25519MLKEM768 선호·키쉐어 X25519ML… #link("https://openssl-library.org/post/2025-03-25-openssl-3.5-beta/")[#raw("openssl-library.org")], #link("https://www.rapid7.com/db/vulnerabilities/cve-2026-2673/")[#raw("rapid7.com")]
+ KpqC 최종: KEM NTRU+, SMAUG-T / 서명 HAETAE, AIMer (2025-01 발… #link("https://pqshield.com/?p=7048")[#raw("pqshield.com")]
+ 양자과학기술 및 양자산업 육성에 관한 법률: 2024-11-01 시행; 2026-05-19 개정(법률 … #link("https://www.law.go.kr/LSW/lsRvsDocInfoR.do?lsiSeq=286075")[#raw("law.go.kr")], #link("https://mobile.newsis.com/view/NISX20241031_0002941105")[#raw("mobile.newsis.com")]
+ TF-QKD 1,002 km(실험실 스풀, 0.16 dB/km, 0.0034 bps), PRL 130,… #link("https://english.cas.cn/newsroom/research_news/phys/202306/t20230627_332538.shtml")[#raw("english.cas.cn")], #link("https://arxiv.org/abs/2303.15795v1")[#raw("arxiv.org")]
+ Go 1.24 crypto/tls 기본 X25519MLKEM768, GODEBUG=tlsmlkem=0,… #link("https://tip.golang.org/src/crypto/tls/defaults.go")[#raw("tip.golang.org")]

=== 71장 의도 기반·자율 네트워크
+ TM Forum AN 레벨 L0–L5. 80개 사업자 조사, 75% 투자 확대, 81% 2030년까지 … #link("https://www.lightreading.com/network-platforms/autonomy-in-action-achieving-l4-networks-at-scale")[#raw("lightreading.com")]
+ KT 2021-10-25 장애: 11:16경 시작 약 89분. 부산 기업망 라우터 교체 작업 중 IS-… #link("https://www.asiae.co.kr/en/article/2021102915001993346")[#raw("asiae.co.kr")], #link("https://www.thestar.com.my/tech/tech-news/2021/10/25/routing-error-caused-network-outage-south-korean-telco-kt-says")[#raw("thestar.com.my")]
+ RFC 9316 Intent Classification (IRTF NMRG, 2022-10, Infor… #link("https://www.rfc-editor.org/rfc/rfc9316.html")[#raw("rfc-editor.org")]
+ 국내: LGU+ 2026-02 AI 에이전트·디지털 트윈 상용망 적용 발표, TM Forum L4 미달… #link("https://biz.newdaily.co.kr/site/data/html/2026/02/10/2026021000035.html")[#raw("biz.newdaily.co.kr")], #link("https://www.ddaily.co.kr/page/view/2026021012423847622")[#raw("ddaily.co.kr")], #link("https://www.ddaily.co.kr/page/view/2026062511191632763")[#raw("ddaily.co.kr")]

== Part 10 Rust 네트워크 프로그래밍 실전
=== 기타 자료
+ 참고: Aya book WireGuard 백서(Donenfeld, NDSS 2017), RFC 1035… #link("https://aya-rs.dev/book/start/hello-xdp")[#raw("aya-rs.dev")]
+ aya 0.16.0 / aya-ebpf 0.3.0 API 문서(79장 예제 대조). #link("https://docs.rs/aya/0.16.0/aya/programs/xdp/struct.Xdp.html")[#raw("docs.rs")]
+ boringtun 0.7.1 `noise::Tunn` 문서(81장). #link("https://docs.rs/boringtun/0.7.1/boringtun/noise/struct.Tunn.html")[#raw("docs.rs")]
]
