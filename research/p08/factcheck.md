# Part 8 팩트체크 (2026-11-28)

| 항목 | 장 | 결과 | 출처 |
|---|---|---|---|
| OWASP LLM Top 10 2025 LLM01–10 명칭 | ch63 | 확인 | https://genai.owasp.org/llm-top-10/ , https://www.hackerone.com/ai/owasp-top-10-llms-2025 |
| OWASP 2026 판: 2026-08 공개, 1위 Prompt Injection, 3위 Excessive Agency (06–10위는 본문에서 언급 안 함) | ch63 | 확인 | https://www.helpnetsecurity.com/2026/08/06/owasp-2026-llm-top-10-released/ , https://genai.owasp.org/home/resources/owasp-genai-llm-top-10-2026/ |
| EchoLeak CVE-2025-32711, Aim Security, 2025-06 공개 | ch63 | 확인 | https://thehackernews.com/2025/06/zero-click-ai-vulnerability-exposes.html |
| MCP 2026-07-28: 세션·initialize 제거, DCR deprecated→CIMD 우선 | ch64 | 확인 | https://modelcontextprotocol.io/specification/2026-07-28/changelog |
| MCP RFC 9207 iss: 서버 포함은 SHOULD, iss가 있으면 클라이언트 MUST 비교 | ch64 | 수정 | https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization |
| MCP step-up: 403 insufficient_scope, 이전 스코프와 합집합 요청 | ch64 | 확인 | https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization |
| MCP RFC 9728 PRM MUST, 401 + resource_metadata | ch64 | 확인 | 같은 문서 |
| 한국 AI 기본법 시행령 개정 국무회의 통과 2026-07-14 | ch67 | 확인 | https://biz.sbs.co.kr/amp/article/20000322436 , https://www.ddaily.co.kr/page/view/2026071414510894297 |
| 최초 시행령 공포일 | ch67 | 표현 완화(본문에 날짜 없음, 미확인) | - |
| 과태료 계도기간 최소 1년 이상(정부 방침) | ch67 | 확인 | https://www.mt.co.kr/tech/2025/12/31/2025123009504430416 |
| 10^26 FLOP 안전성 의무 기준 | ch67 | 표현 완화(보도 기반, 공포본 재확인 권장) | https://www.ddaily.co.kr/page/view/2026072017153663628 |
| EU AI Act 제73조 15일/10일/2일 | ch67 | 확인 | https://eur-lex.europa.eu/eli/reg/2024/1689/oj |
| EU AI Act 전문 제55항(사이버보안 전용 구성요소는 안전 부품 아님) | ch67 | 확인 | https://eur-lex.europa.eu/eli/reg/2024/1689/oj |
| EU AI Act 제51조 10^25 FLOP, 제55조, 제99조·제101조 과징금 | ch67 | 확인 | https://eur-lex.europa.eu/eli/reg/2024/1689/oj |
| GDPR 제33조 72시간, NIS2 제23조 24h/72h/1개월 | ch67 | 확인 | https://eur-lex.europa.eu/eli/reg/2016/679/oj , https://eur-lex.europa.eu/eli/dir/2022/2555/oj |
| 개인정보보호법 72시간(시행령 제39조, 1천 명 이상 신고) | ch67 | 확인 | https://www.law.go.kr/법령/개인정보보호법시행령 |
| 정보통신망법 침해사고 24시간 이내 신고 | ch67 | 확인 | https://www.law.go.kr/법령/정보통신망이용촉진및정보보호등에관한법률시행령 |
| JA4: 정렬, 서명 알고리즘 원래 순서로 c 해시에 결합, ja4_r/ja4_o | ch62 | 확인 | https://github.com/FoxIO-LLC/ja4/blob/main/technical_details/JA4.md |
| Axelsson, Base-Rate Fallacy, ACM CCS 1999 | ch62 | 확인 | https://dl.acm.org/doi/10.1145/319709.319710 |
| Isolation Forest, Liu·Ting·Zhou, ICDM 2008 | ch62 | 확인 | https://doi.org/10.1109/ICDM.2008.17 |
| DCQCN 파라미터 Kmin/Kmax/Pmax/g, Rc←Rc(1−α/2) (SIGCOMM 2015) | ch61 | 확인 | https://doi.org/10.1145/2785956.2787484 |
| Meta 수신자 주도 트래픽 승인(집합 통신 라이브러리) | ch61 | 확인 | https://engineering.fb.com/wp-content/uploads/2024/08/sigcomm24-final246.pdf |
| UET SES/PDS/CMS/TSS, NSCC/RCCC, LLR, 패킷 트리밍 | ch61 | 확인 | https://arxiv.org/html/2508.08906v1 |
| 트리밍 효과 "수백 µs → 한 RTT" 수치 | ch61 | 표현 완화 | https://arxiv.org/html/2508.08906v1 |
| GTG-1002 (2025-11) 수치 | ch65 | 확인 | https://www.anthropic.com/news/disrupting-AI-espionage |
| GTG-2002: 최소 17개 조직, 비암호화 협박, 일부 50만 달러 초과 | ch65 | 확인 | https://www.anthropic.com/news/detecting-countering-misuse-aug-2025 |
| GTIG PROMPTFLUX/PROMPTSTEAL | ch65 | 확인 | https://cloud.google.com/blog/topics/threat-intelligence/threat-actor-usage-of-ai-tools |
| OpenAI 2025-10 보고서 | ch65 | 확인 | https://openai.com/global-affairs/disrupting-malicious-uses-of-ai-october-2025/ |
| Microsoft AI 난독화 SVG 피싱(2025-08-28 탐지) | ch65 | 확인 | https://www.microsoft.com/en-us/security/blog/2025/09/24/ai-vs-ai-detecting-an-ai-obfuscated-phishing-campaign/ |
| 계보 표: 모리스 웜 1988, Code Red 2001/Slammer 2003, Mirai 2016, CGC 2016 Mayhem | ch65 | 확인 | https://www.darpa.mil/research/programs/cyber-grand-challenge |
| 계보 표 "2010년대 자동 스캐너·익스플로잇 프레임워크" | ch65 | 수정(2000–2010년대, Metasploit 2003) | https://www.metasploit.com/ |
| Suricata 규칙: dotprefix 사용 시 pcre가 점 없이 시작 → 매칭 불가 | ch65 | 수정(`/^\.generativelanguage\./`, 줄바꿈 주석 추가) | https://docs.suricata.io/en/latest/rules/transforms.html#dotprefix |
| Sigma 규칙(proxy, zeek dns) 문법 | ch65, ch66 | 확인 | https://sigmahq.io/docs/basics/rules.html |
| Zeek SumStats 스크립트 문법 | ch64, ch65 | 확인 | https://docs.zeek.org/en/master/frameworks/sumstats.html |

비고: 이번 세션 웹 검색 한도에 걸려 일부 법령(국내 고시·시행령 조문)은 이전 노트와 법령 일반 지식으로 대조했다. 공포본 조문은 법제처에서 재확인 권장.
