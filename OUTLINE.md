# The Network — 네트워크 바이블 · 상세 목차와 진행 현황

목표 약 2000p (B5). 장마다 SVG 도식 1개 이상, 현장 사례·보안 관점 박스, 요약·연습문제를 넣는다.
상태: ● 미착수 · ● 초안 · ● 완료

| 부 | 범위 | 목표 p |
|---|---|---|
| 1 기초와 역사 | 1–6장 | 150 |
| 2 고전 프로토콜 | 7–16장 | 200 |
| 3 현대 네트워크 | 17–28장 | 250 |
| 4 클라우드·하이퍼스케일 | 29–36장 | 200 |
| 5 글로벌 망과 주요 기업 | 37–43장 | 180 |
| 6 국내 엔터프라이즈·기관 망 | 44–50장 | 180 |
| 7 네트워크 보안 | 51–60장 | 250 |
| 8 AI와 네트워크 보안 | 61–67장 | 200 |
| 9 미래 네트워크 | 68–71장 | 120 |
| 10 Rust 네트워크 프로그래밍 | 72–82장 | 250 |
| 부록 | A–E | 70 |

## 1부 기초와 역사
1. ● 전신에서 인터넷까지: 통신 150년 — 도식: 연표
2. ● ARPANET, NSFNET, 상용 인터넷의 탄생 — 도식: 1969 IMP 4노드
3. ● 계층 모델: OSI 7계층과 TCP/IP — 도식: 캡슐화
4. ● 물리 계층: 구리, 광, 무선, 변조 — 도식: 광 트랜시버/DWDM
5. ● 데이터링크와 이더넷 — 도식: 프레임 구조, 10M→800G
6. ● 스위칭, VLAN, STP, LACP — 도식: 루프와 STP 블로킹

## 2부 고전 프로토콜
7. ● IPv4·서브넷·CIDR·NAT  8. ● IPv6  9. ● ARP·ICMP·NDP
10. ● 라우팅 기초와 RIP/EIGRP  11. ● OSPF·IS-IS
12. ● **TCP 심층 해부**   13. ● UDP와 실시간 전송(RTP)
14. ● BGP와 인터넷 라우팅  15. ● DNS·DHCP·NTP  16. ● HTTP/1.x, 레거시 WAN(X.25, FR, ATM, SONET/SDH)

## 3부 현대 네트워크
17. ● MPLS·L3VPN  18. ● Segment Routing(SR-MPLS/SRv6)  19. ● 데이터센터 Clos/Spine-Leaf
20. ● VXLAN·EVPN  21. ● SDN·OpenFlow·P4  22. ● NFV와 SD-WAN
23. ● TLS·HTTP/2·HTTP/3·QUIC  24. ● CDN과 Anycast  25. ● 로드밸런싱(L4/L7, GSLB)
26. ● Wi-Fi 6/7  27. ● LTE/5G 코어(SBA, 네트워크 슬라이싱)  28. ● 관측성: SNMP→Streaming Telemetry, NetFlow/IPFIX

## 4부 클라우드·하이퍼스케일
29. ● AWS 네트워크(VPC, TGW, Nitro)  30. ● Google(B4, Jupiter, Andromeda)  31. ● Azure·Meta(Express Backbone)
32. ● 해저케이블과 육양국  33. ● IXP와 피어링 경제학  34. ● 쿠버네티스 네트워킹(CNI)
35. ● eBPF·Cilium  36. ● 서비스 메시(Istio, Ambient)

## 5부 글로벌 망과 주요 기업
37. ● Tier-1 ISP와 트랜짓 계층  38. ● 인터넷 거버넌스(ICANN, RIR, IETF)
39. ● Cloudflare·Akamai 엣지망  40. ● 장비 생태계(Cisco, Juniper/HPE, Arista, Nokia, Huawei)
41. ● 국내 통신3사 백본과 KIX  42. ● 국내 IDC·클라우드(네이버·KT·NHN)  43. ● 중국·유럽 망 주권과 지정학

## 6부 국내 엔터프라이즈·기관 망 (공개 자료 기반 참조 모델)
44. ● 금융권 망분리와 전자금융감독규정, 2024–2025 규제 완화
45. ● 은행 망 참조 아키텍처: 계정계·정보계·대외계·인터넷망
46. ● 금융결제원·VAN·대외기관 연동
47. ● 대기업 그룹망과 글로벌 법인 연결(SD-WAN)
48. ● 공공기관 망분리와 N2SF(국가망보안체계)
49. ● 국가정보통신망·행정망, 장애 사례와 교훈
50. ● 제로트러스트 가이드라인 2.0과 전환 사례

## 7부 네트워크 보안
51. ● 위협 모델과 Kill Chain/ATT&CK  52. ● 방화벽·IPS·WAF  53. ● VPN: IPsec·WireGuard
54. ● PKI·TLS 1.3·포스트양자암호(ML-KEM)  55. ● DDoS와 스크러빙  56. ● DNS·BGP 보안(DNSSEC, RPKI)
57. ● 제로트러스트·SASE·SSE  58. ● NDR·SIEM·SOAR  59. ● OT/ICS 망 보안
60. ● 침해 사례 분석(공급망, 통신사 침해 등)

## 8부 AI와 네트워크 보안
61. ● AI 데이터센터 네트워크(InfiniBand, RoCEv2, UEC)
62. ● ML 기반 트래픽 분석·이상 탐지
63. ● LLM 서비스 아키텍처 보안(게이트웨이, 프롬프트 인젝션, 데이터 유출)
64. ● 에이전트 통신 보안: MCP·A2A, 툴 권한, egress 통제
65. ● AI 에이전트 기반 공격: 자동화 정찰·피싱·취약점 탐색의 아키텍처와 공개 사례(방어 관점)
66. ● 에이전틱 SOC와 자율 방어 아키텍처
67. ● AI 거버넌스·규제(EU AI Act, 국내 AI 기본법)

## 9부 미래 네트워크
68. ● 6G와 AI-네이티브 RAN  69. ● LEO 위성 인터넷(Starlink 등)
70. ● 양자 네트워크·QKD  71. ● 의도 기반·자율 네트워크

## 10부 Rust 네트워크 프로그래밍
72. ● **tokio로 만드는 TCP 프록시** 
73. ● std::net과 블로킹 소켓  74. ● 패킷 파싱(etherparse)·pcap
75. ● 비동기 DNS 리졸버  76. ● TLS 종단 프록시(rustls, SNI)  77. ● QUIC(quinn)
78. ● 미니 BGP 스피커  79. ● eBPF/XDP(aya)  80. ● 미니 IDS·포트 스캔 탐지
81. ● WireGuard(boringtun)  82. ● 성능 측정과 튜닝

## 부록
A 용어집 · B RFC 색인 · C 명령어 치트시트 · D 참고문헌 · E 찾아보기

## 집필 규칙
- 국내 기관 망: 공개 규정·발표 자료 기반 일반화 모델, 출처 `research/` 에 기록.
- AI 공격: 아키텍처·탐지·방어 중심, 무기화 가능한 코드는 넣지 않는다.
- 새 장: `chapters/pNN/chNN-*.typ`, 도식 `figures/pNN/`, 코드 `code/crates/chNN-*`, `book.typ` 에 include.

## 현황 (2026-11-28)
초판 원고 완료: 전체 2104쪽(B5, 2판 디자인·쪽번호 찾아보기), 82장 + 부록 A–E, Rust 예제 22개 크레이트 104개 테스트 통과.
미확인 사실 목록은 research/pNN/*.md 참고(교정 단계에서 확인).
