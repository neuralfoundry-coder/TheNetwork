# Part 7 팩트체크 (2026-11-28)

| 항목 | 장 | 결과 | 출처 |
|---|---|---|---|
| Volt Typhoon AA24-038A 2024-02-07, 최소 5년 접근, KV 봇넷(EoL Cisco·NETGEAR SOHO), DOJ 무력화 | ch51, ch60 | 확인 | https://www.cisa.gov/news-events/cybersecurity-advisories/aa24-038a |
| Ivanti CVE-2025-22457 스택 버퍼 오버플로, 2025-04 공개, 중국 연계(UNC5221) 악용, KEV | ch53 | 확인 | https://nvd.nist.gov/vuln/detail/CVE-2025-22457 ; https://www.rapid7.com/blog/post/2025/04/03/etr-ivanti-connect-secure-cve-2025-22457-exploited-in-the-wild/ |
| Fortinet SSL-VPN 언어 파일 폴더 symlink 읽기 전용 지속성(2025-04-10 공지) | ch53 | 확인 | https://www.fortiguard.com/psirt/FG-IR-25-934 ; https://cyber.gc.ca/en/alerts-advisories/compromise-persistent-access-fortinet-fortios-products-cve-2022-42475-cve-2023-27997-cve-2024-21762 |
| OpenSSL 3.5 기본 key_share X25519MLKEM768 + X25519, 하이브리드 우선 | ch54 | 확인 | https://openssl-library.org/news/openssl-3.5-notes |
| OpenSSH 9.9 mlkem768x25519-sha256 추가, 10.0 기본 | ch54 | 확인 | https://www.openssh.com/pq.html ; https://www.openssh.com/txt/release-10.0 |
| strongSwan `x25519-ke1_mlkem768` 문법, ke1–ke7 | ch53 | 확인 | https://docs.strongswan.org/docs/latest/config/proposals.html |
| strongSwan 6.0(2024-12-03) ML-KEM 백엔드: "OpenSSL 3.5 이상"은 출시 시점 기준 부정확 → ml/botan/wolfssl/AWS-LC로 수정 | ch53 | 수정 | https://strongswan.org/blog/2024/12/03/strongswan-6.0.0-released.html |
| 루트 키 태그 20326(KSK-2017), 38696(KSK-2024) | ch56 | 확인 | https://data.iana.org/root-anchors/root-anchors.xml |
| KeyTrap 패치: BIND 9.16.48/9.18.24/9.19.21 | ch56 | 확인 | https://www.isc.org/blogs/2024-bind-security-release/ |
| KeyTrap 패치: Unbound 1.19.1 | ch56 | 확인 | https://nlnetlabs.nl/projects/unbound/security-advisories/ |
| KeyTrap 패치: PowerDNS Recursor 4.8.6/4.9.3/5.0.2 | ch56 | 확인 | https://docs.powerdns.com/recursor/security-advisories/powerdns-advisory-2024-01.html |
| KeyTrap 패치: Knot Resolver 5.7.1 | ch56 | 확인 | https://www.knot-resolver.cz/2024-02-13-knot-resolver-5.7.1.html |
| KT 과징금 약 540억 원 의결일 | ch60 | 표현 완화(본문 이미 "보도 기준", 의결일 미기재 유지; 1차 출처 미확인) | — |
| CrowdStrike 영향 약 850만 대(Microsoft 추산) | ch60 | 확인 | https://blogs.microsoft.com/blog/2024/07/20/helping-our-customers-through-the-crowdstrike-outage/ |
| Snowflake 약 165개 조직 통보(UNC5537) | ch60 | 확인 | https://cloud.google.com/blog/topics/threat-intelligence/unc5537-snowflake-data-theft-extortion |
| 국내 PQC 로드맵 명칭·연도(「…종합 로드맵(마스터플랜)」 2023) | ch54 | 표현 완화 | — |
| 금융보안원 PQC "시범 적용" | ch54 | 표현 완화 | — |
| Suricata `modbus: function N`, `access write holding, address a<>b` 문법 | ch59 | 확인 | https://docs.suricata.io/en/latest/rules/modbus-keyword.html |
| Suricata `absent` 키워드 8.0 도입(7.0 문서에 없음) | ch58 | 확인 | https://docs.suricata.io/en/suricata-8.0.0/rules/payload-keywords.html |
| Entra CAE 토큰 최대 28시간 | ch57 | 확인 | https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-continuous-access-evaluation |
| Cloudflare 5.6 Tbps(2024-10-29, Mirai 변종) | ch55 | 확인 | https://blog.cloudflare.com/ddos-threat-report-for-2024-q4/ |
| Cloudflare 7.3 Tbps(2025-05 중순, 다중 벡터 UDP) | ch55 | 확인 | https://blog.cloudflare.com/defending-the-internet-how-cloudflare-blocked-a-monumental-7-3-tbps-ddos/ |
| Rapid Reset 봇넷 약 2만 대 | ch55 | 확인 | https://blog.cloudflare.com/zero-day-rapid-reset-http2-record-breaking-ddos-attack/ |
| Aisuru 펌웨어 업데이트 서버 침해 | ch55 | 표현 완화(본문 기존 "일부 보고" 유지) | — |
| 2026년 주요 네트워크 보안 사고(ch60 추가 후보) | ch60 | 미추가: 검색 한도 소진으로 1차 출처 확보 불가 | — |
