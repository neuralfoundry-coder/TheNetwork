#import "/style/theme.typ": *

= NDR·SIEM·SOAR

#intro[
  - 보안 관제의 데이터 원천: 플로우, 메타데이터 로그, 패킷, 엔드포인트·클라우드 로그
  - Zeek로 만드는 네트워크 메타데이터와 스크립트 기반 탐지
  - 암호화 트래픽 분석: JA3에서 JA4+로, 비콘 탐지(Rust 구현)
  - SIEM 파이프라인: 정규화(OCSF·ECS), Sigma 규칙과 탐지 코드화
  - XDR과 NDR의 관계, SOAR 플레이북과 자동 대응의 경계
  - 관제 지표(MTTD·MTTR), 경보 피로, 국내 보안관제 체계
]

== 보이지 않으면 막을 수 없다

예방 통제는 언젠가 뚫린다. 51장에서 본 것처럼, 공격자는 정상 계정과 정상 도구를 쓰고(LotL), 엣지 장비의 제로데이로 들어온다. 이때 남는 방어선은 *탐지와 대응* 이다. 침해 조사 보고서들은 공격자가 내부에 머문 기간(dwell time)이 여전히 수 주에서 수 개월에 이른다고 보고한다. 이 기간을 줄이는 것이 관제 체계의 목표다.

관제 체계를 구성하는 세 기술의 역할은 다음과 같다.

#table(
  columns: (auto, 1fr, 1fr),
  [기술], [역할], [강점],
  [NDR(Network Detection and Response)], [네트워크 트래픽에서 위협 행위 탐지], [에이전트 설치 불가 자산(IoT, OT, 네트워크 장비)까지 관찰, 우회 어려움],
  [SIEM(Security Information and Event Management)], [여러 원천의 로그 수집·정규화·상관 분석·보존], [전사 가시성, 규정 준수, 장기 조사],
  [SOAR(Security Orchestration, Automation and Response)], [경보 처리 자동화, 플레이북, 사례 관리], [반복 작업 제거, 대응 속도와 일관성],
  [EDR/XDR], [엔드포인트 행위 탐지·대응, 통합 확장], [프로세스 수준 맥락, 즉시 격리],
)

네트워크의 강점은 *공격자가 피하기 어렵다* 는 데 있다. 공격자는 엔드포인트에서 EDR을 끄거나 로그를 지울 수 있지만, 통신을 하는 한 네트워크에는 흔적이 남는다. 반대로 약점은 *암호화* 와 *맥락 부족* 이다. 패킷만으로는 어떤 프로세스가 통신했는지 모른다. 그래서 NDR과 EDR은 서로를 보완한다. 이 둘과 SIEM을 결합하는 개념을 Gartner는 *SOC 가시성 삼각형* 이라 불렀다.

== 네트워크 텔레메트리

=== 세 가지 해상도

#table(
  columns: (auto, 1fr, 1fr, auto),
  [유형], [내용], [용도], [저장 비용],
  [플로우(NetFlow v9, IPFIX, sFlow)], [5-tuple, 바이트·패킷 수, 시작·종료 시각], [대량 트래픽 이상, 스캔, 유출 볼륨, DDoS], [낮음],
  [메타데이터 로그(Zeek, Suricata)], [프로토콜 필드: DNS 질의, HTTP 헤더, TLS SNI·지문, 인증서], [위협 헌팅, 상관 분석, 장기 조사], [중간],
  [전체 패킷(PCAP)], [모든 바이트], [포렌식, 페이로드 확인, 규칙 검증], [매우 높음],
)

실무에서는 *플로우는 전 구간, 메타데이터는 핵심 구간(인터넷 경계, 데이터센터 코어, 관리망), PCAP은 링 버퍼로 수일* 정도를 보관하는 조합이 일반적이다. 사고가 나면 PCAP 링 버퍼에서 관련 시간대만 추출해 보존한다.

=== 수집 지점

수집 지점 설계는 51장의 위협 모델을 따른다. 인터넷 경계만 보면 내부 수평 이동을 놓친다. 최소한 다음 지점에 센서가 필요하다.

- 인터넷 경계(프록시·방화벽 안쪽, NAT 이전 내부 주소가 보이는 곳)
- 데이터센터 코어(서버 간 동서 트래픽)
- 관리망과 점프 호스트 구간
- 클라우드: VPC 플로우 로그, 트래픽 미러링
- 원격 근무: ZTNA·SSE 로그(57장)

TAP과 SPAN의 차이도 고려해야 한다. SPAN(포트 미러)은 스위치 부하가 높으면 패킷을 버리고, 오류 프레임을 복사하지 않는다. 핵심 구간은 패시브 TAP과 패킷 브로커로 구성하고, 센서의 드롭 카운터를 반드시 감시한다. "센서가 30% 드롭하고 있었다"는 사실을 사고 후에 아는 것은 흔한 실패다.

== Zeek

=== 구조와 로그

Zeek(구 Bro)는 1990년대 Vern Paxson이 만든 네트워크 보안 모니터로, 시그니처 매칭보다 *프로토콜 분석과 이벤트 기반 스크립팅* 에 초점을 둔다. 트래픽을 파싱해 연결·프로토콜별 구조화된 로그를 만들고, 이벤트(`dns_request`, `ssl_established`, `http_header` 등)에 스크립트를 걸어 맞춤 탐지를 구현한다.

#table(
  columns: (auto, 1fr),
  [로그], [주요 필드],
  [conn.log], [uid, 5-tuple, 지속 시간, 바이트, 연결 상태(S0, SF, REJ 등), 히스토리],
  [dns.log], [질의, 유형, 응답, rcode, TTL],
  [ssl.log], [버전, SNI, 암호 스위트, JA3/JA4(패키지), 인증서 체인 uid],
  [x509.log], [인증서 주체·발급자·유효기간·SAN],
  [http.log], [메서드, 호스트, URI, User-Agent, 상태 코드],
  [files.log], [전송 파일의 MIME, 해시, 크기],
  [notice.log], [스크립트가 발생시킨 경보],
  [weird.log], [프로토콜 위반·이상 동작],
)

모든 로그는 같은 연결에 대해 같은 `uid` 를 공유하므로, conn.log에서 이상한 연결을 찾고 uid로 dns·ssl·files 로그를 연결해 전체 그림을 그릴 수 있다. Zeek는 *Community ID* 도 지원해 Suricata 등 다른 도구의 로그와 흐름을 연결할 수 있다.

=== 스크립트 예: 자체 서명 인증서와 신규 외부 목적지

```zeek
# local-tn.zeek — 서버 존에서 외부로 나가는 TLS 중 자체 서명 인증서 경보
@load base/protocols/ssl
@load base/frameworks/notice

module TN;

export {
    redef enum Notice::Type += { Server_Zone_SelfSigned_TLS, DNS_Long_Label };
    const server_nets: set[subnet] = { 10.30.0.0/16 } &redef;
}

event ssl_established(c: connection)
    {
    if ( c$id$orig_h !in server_nets ) return;
    if ( ! c$ssl?$cert_chain || |c$ssl$cert_chain| == 0 ) return;
    local cert = c$ssl$cert_chain[0]$x509$certificate;
    if ( cert$subject == cert$issuer )
        NOTICE([$note=Server_Zone_SelfSigned_TLS, $conn=c,
                $msg=fmt("서버존 자체서명 TLS: %s -> %s (SNI %s)",
                         c$id$orig_h, c$id$resp_h, c$ssl?$server_name ? c$ssl$server_name : "-"),
                $identifier=cat(c$id$orig_h, c$id$resp_h), $suppress_for=1hr]);
    }

event dns_request(c: connection, msg: dns_msg, query: string, qtype: count, qclass: count)
    {
    local labels = split_string(query, /\./);
    for ( i in labels )
        if ( |labels[i]| >= 50 )
            {
            NOTICE([$note=DNS_Long_Label, $conn=c,
                    $msg=fmt("긴 DNS 레이블(%d자): %s", |labels[i]|, query),
                    $identifier=cat(c$id$orig_h), $suppress_for=10min]);
            break;
            }
    }
```

== 암호화 트래픽 분석

=== 핸드셰이크 지문: JA3에서 JA4+로

TLS 페이로드는 암호화되지만 ClientHello는 대부분 평문이다. 클라이언트 구현마다 지원 버전, 암호 스위트 순서, 확장 목록이 달라서, 이를 정규화해 해시한 값으로 *클라이언트 소프트웨어를 식별* 할 수 있다. 2017년 Salesforce가 공개한 *JA3* 가 시작이었다. 그러나 Chrome이 2023년 확장 순서를 무작위화하면서 JA3의 효과는 크게 떨어졌다.

2023년 FoxIO의 John Althouse가 공개한 *JA4+* 는 이 문제를 해결하고 범위를 넓혔다.

#table(
  columns: (auto, 1fr),
  [지문], [대상],
  [JA4], [TLS ClientHello — 확장을 정렬해 순서 무작위화에 강함, 사람이 읽을 수 있는 접두부],
  [JA4S], [TLS ServerHello],
  [JA4H], [HTTP 클라이언트(헤더 순서, 쿠키 유무, 언어)],
  [JA4X], [X.509 인증서 생성 방식],
  [JA4SSH], [SSH 트래픽 패턴(대화형/파일 전송/역방향 셸 구분)],
  [JA4T/JA4TS], [TCP 옵션·윈도우(OS 추정)],
)

JA4 값은 `t13d1516h2_8daaf6152771_e5627efa2ab1` 형태로, 앞부분(`t13d1516h2`)만 봐도 "TCP, TLS 1.3, SNI 있음, 암호 스위트 15개, 확장 16개, ALPN h2"를 알 수 있다. Suricata 7, Zeek 패키지, Wireshark, 여러 상용 NDR이 JA4를 지원한다. 지문은 Pyramid of Pain(51장)의 '도구' 층에 해당한다. 공격자가 바꿀 수는 있지만, 바꾸려면 TLS 라이브러리나 설정을 바꿔야 하므로 IP·도메인보다 오래간다. 다만 지문은 *식별* 이지 *판정* 이 아니다. 같은 Go 라이브러리를 쓰는 정상 도구와 악성 도구는 같은 JA4를 가진다. 지문은 다른 신호(목적지 평판, 신규 도메인, 비콘 패턴)와 결합해야 한다.

=== 비콘 탐지

C2 임플란트는 대개 주기적으로 지휘 서버에 접속해 명령을 확인한다. 이 *비콘(beacon)* 은 일정 간격에 지터(무작위 흔들림)를 섞어 탐지를 피하려 하지만, 사람의 웹 사용과는 통계적 패턴이 다르다.

#fig("/figures/p07/ch58-beacon.svg", [사람의 연결 패턴과 비콘의 연결 패턴 비교])

다음은 한 (출발지, 목적지) 쌍의 연결 시각 목록으로 비콘 의심 점수를 계산하는 Rust 구현이다. 지터에 강하도록 표준편차 대신 *중앙값 절대 편차(MAD)* 를 사용하고, 표본 수가 많을수록 확신을 높인다. RITA 같은 오픈소스 도구도 유사한 통계(간격 분포의 왜도·MAD·연결 수·데이터 크기 일관성)를 조합한다.

#raw(read("/code/crates/ch58-beacon/src/lib.rs"), lang: "rust", block: true)

```sh
$ cd code && cargo test -p ch58-beacon
test tests::regular_beacon_with_jitter_scores_high ... ok
test tests::human_browsing_scores_low ... ok
test tests::too_few_samples ... ok
test tests::unsorted_input_is_handled ... ok
```

실무에서는 Zeek conn.log를 24시간 단위로 (출발지, 목적지 또는 SNI) 쌍으로 묶고, 점수 상위 쌍 중 *허용목록(업데이트 서버, 모니터링, NTP)에 없고, 목적지가 최근 등록 도메인이거나 평판이 낮은* 것을 헌팅 대상으로 올린다. 공격자가 지터를 50% 이상으로 키우거나 수 시간 간격의 느린 비콘을 쓰면 통계적 탐지가 어려워지므로, 관측 창을 길게(수일) 잡는 분석을 병행한다.

== SIEM 파이프라인

=== 구조

#fig("/figures/p07/ch58-pipeline.svg", [수집에서 대응까지 보안 텔레메트리 파이프라인])

SIEM의 성패는 탐지 규칙보다 *데이터 파이프라인* 에서 갈린다. 파싱이 깨진 로그, 시간대가 틀린 타임스탬프, 자산 정보가 없는 IP는 아무리 좋은 규칙으로도 의미 있는 경보를 만들지 못한다.

=== 정규화 스키마

원천마다 필드 이름이 다르다(`src_ip`, `SourceAddress`, `id.orig_h`, `client.ip`). 규칙을 원천마다 따로 쓰지 않으려면 공통 스키마로 정규화해야 한다.

#table(
  columns: (auto, 1fr),
  [스키마], [특징],
  [ECS(Elastic Common Schema)], [Elastic 생태계 표준, OpenTelemetry 시맨틱 규약과 통합 진행],
  [OCSF(Open Cybersecurity Schema Framework)], [2022년 AWS·Splunk 등이 시작한 업체 중립 스키마, 이벤트 클래스 기반, 2024년 Linux Foundation 이관],
  [CIM(Splunk Common Information Model)], [Splunk 데이터 모델],
)

=== Sigma와 탐지 코드화

*Sigma* 는 SIEM 중립적인 탐지 규칙 형식이다. YAML로 규칙을 쓰고, 변환기(pySigma)로 각 SIEM의 질의 언어로 바꾼다. 커뮤니티 저장소에는 수천 개의 규칙이 ATT&CK 태그와 함께 공개되어 있다.

```yaml
title: 서버 존에서 외부 DNS 서버로 직접 질의
id: 4b1c2e7a-3f0d-4d61-9a3e-8f2b7c1d9e10
status: stable
description: 내부 리졸버를 우회한 외부 DNS 질의는 터널링·C2·설정 오류의 신호
references:
  - https://attack.mitre.org/techniques/T1071/004/
author: TN SOC
date: 2026-03-01
tags:
  - attack.command-and-control
  - attack.t1071.004
logsource:
  product: zeek
  service: dns
detection:
  selection:
    id.orig_h|cidr: '10.30.0.0/16'
  filter_internal_resolver:
    id.resp_h:
      - '10.0.0.53'
      - '10.0.1.53'
  condition: selection and not filter_internal_resolver
fields: [ id.orig_h, id.resp_h, query ]
falsepositives:
  - 신규 서버 구축 시 잘못된 resolv.conf
level: high
```

탐지 규칙을 코드처럼 다루는 *Detection-as-Code* 가 현대 SOC의 표준이다.

+ 규칙은 Git 저장소에서 관리하고, 변경은 풀 리퀘스트로 리뷰한다.
+ CI에서 문법 검사, 스키마 필드 검증, *테스트 데이터에 대한 양성·음성 시험* 을 자동 실행한다.
+ 각 규칙에 ATT&CK 태그, 대응 절차(런북) 링크, 예상 오탐, 담당자를 메타데이터로 둔다.
+ 배포 후 경보량과 오탐률을 측정해 규칙의 수명주기(실험 → 안정 → 폐기)를 관리한다.

=== 상관 분석과 위험 기반 경보

단일 이벤트 규칙은 오탐이 많다. 현대 SIEM은 개별 신호에 위험 점수를 매기고 *개체(사용자·호스트)별로 누적* 해, 임계값을 넘을 때만 경보를 올리는 위험 기반 경보(RBA)를 쓴다. CRS의 이상 점수 모델(52장)과 같은 발상이다. 예를 들어 "새 국가에서 VPN 로그인(10점) + 처음 보는 서버로 SSH(15점) + 대용량 외부 전송(25점)"이 하루 안에 같은 사용자에게 쌓이면 경보가 된다.

== SOAR와 자동 대응

=== 플레이북

SOAR는 경보 처리 절차를 *플레이북* 으로 코드화한다. 다음은 "서버의 의심스러운 외부 비콘" 경보에 대한 플레이북의 개념적 예다.

```yaml
playbook: server-beacon-suspected
trigger: { rule_tag: "tn.beacon", severity: [high, critical] }
steps:
  - id: enrich
    parallel:
      - asset_lookup: { ip: "{{alert.src_ip}}" }          # CMDB: 소유자, 중요도
      - intel_lookup: { indicator: "{{alert.dest}}" }     # 평판, 등록일
      - edr_process:  { host: "{{alert.src_ip}}", dest: "{{alert.dest}}" }   # 통신 프로세스
  - id: decide
    when: "{{intel.malicious}} or ({{intel.domain_age_days}} < 30 and {{edr.process_unsigned}})"
    then: contain
    else: analyst_review
  - id: contain
    requires_approval: "{{asset.criticality}} == 'tier0'"  # 핵심 자산은 사람 승인
    actions:
      - firewall_block: { dest: "{{alert.dest}}", ttl: 24h }
      - edr_isolate:   { host: "{{alert.src_ip}}" }
      - pcap_preserve: { host: "{{alert.src_ip}}", window: "-6h..now" }
  - id: analyst_review
    actions: [ create_case: { queue: "tier2", sla: 1h } ]
  - id: notify
    actions: [ chat_post: { channel: "#soc-incidents" }, ticket_update: {} ]
```

=== 자동화의 경계

자동 대응은 양날의 검이다. 공격자가 오탐을 유도해 자동 차단이 핵심 서비스를 끊게 만들 수도 있고, 잘못된 플레이북 하나가 수백 대의 서버를 격리할 수도 있다. 원칙은 다음과 같다.

- *보강(enrichment)은 전부 자동화*: 조회는 부작용이 없다.
- *되돌리기 쉬운 조치는 자동화*: 단기 TTL의 도메인 차단, 사용자 세션 회수, 일반 단말 격리.
- *영향이 큰 조치는 사람 승인*: 핵심 서버 격리, 대규모 계정 잠금, 라우팅 변경.
- *모든 자동 조치는 기록되고 자동 만료*: 차단 규칙이 영원히 남지 않게 한다.

2025년 이후에는 LLM 기반 에이전트가 경보 분류와 조사 요약을 보조하는 *에이전틱 SOC* 가 빠르게 도입되고 있다. 이 주제는 66장에서 다룬다.

== XDR과 NDR의 위치

XDR(Extended Detection and Response)은 EDR을 중심으로 네트워크·메일·ID·클라우드 원천을 같은 업체 플랫폼에서 통합 분석하는 접근이다. 통합의 장점은 맥락 연결이 자연스럽고 대응 조치가 일관된다는 것, 단점은 업체 종속과 원천 다양성의 제약이다. 오픈 XDR은 서드파티 원천을 받아들이는 방향이다. 어느 쪽이든 *EDR을 설치할 수 없는 자산* (네트워크 장비, OT, IoT, 레거시 서버, 협력사 단말)의 가시성은 NDR이 담당해야 한다. 2024–2025년 통신사 침해 사례(60장)에서 라우터와 리눅스 서버에 숨은 백도어는 EDR이 없거나 보지 못하는 영역이었다.

== 관제 지표와 경보 피로

#table(
  columns: (auto, 1fr),
  [지표], [의미와 주의점],
  [MTTD(평균 탐지 시간)], [침해 시작부터 탐지까지. 측정하려면 사후 조사에서 시작 시점 확정 필요],
  [MTTA(평균 확인 시간)], [경보 발생부터 분석가 확인까지 — 경보 피로의 직접 지표],
  [MTTR(평균 대응·복구 시간)], [탐지부터 봉쇄·복구까지. "봉쇄"와 "완전 복구"를 구분],
  [경보 대비 진양성 비율], [규칙별 측정. 낮은 규칙은 튜닝 또는 폐기],
  [ATT&CK 커버리지], [에뮬레이션으로 검증된 기법 비율(51장)],
  [텔레메트리 건강도], [수집 중단·지연·센서 드롭 — 가장 먼저 봐야 할 지표],
)

경보 피로(alert fatigue)는 SOC의 고질병이다. 하루 수천 건의 경보 중 대부분이 오탐이면, 분석가는 경보를 습관적으로 닫고, 진짜 침해 경보도 함께 닫힌다. 대응 방법은 규칙 수를 늘리는 것이 아니라 *줄이는 것* 이다. 진양성 비율이 낮은 규칙을 위험 점수 신호로 강등하고, 경보 단위를 '이벤트'에서 '사건(개체별 묶음)'으로 바꾼다.

#practice("국내 보안관제 체계")[
  국내 공공 부문은 국가정보원 국가사이버안보센터를 정점으로 부문별 보안관제센터(중앙행정기관, 지자체, 교육, 금융 등)가 계층적으로 운영된다. 금융권은 금융보안원이 통합 관제를 제공하고, 민간 기업은 자체 SOC 또는 보안관제 전문 기업(MSSP)에 위탁한다. 한 공공기관 관제센터는 시그니처 기반 경보 위주의 관제에서 벗어나기 위해 ① 인터넷 경계와 서버팜에 Zeek 센서를 추가해 메타데이터를 1년 보존 ② 국가 공유 위협 정보를 Sigma 규칙과 연동 ③ 주 1회 위협 헌팅(비콘, 신규 도메인, 내부 스캔)을 정례화했다. 이후 경보 수는 40% 줄었지만 실제 침해 탐지 건수는 늘었다고 한다.
]

#security("관제 인프라 자체를 지켜라")[
  SIEM·SOAR는 전사 로그와 대응 권한(방화벽 차단, EDR 격리, 계정 잠금)을 가진 최고 권한 시스템이다. 공격자가 SOAR의 API 키를 탈취하면 방어 도구로 공격할 수 있다. 관제 플랫폼 관리자 계정은 PAM으로, API 키는 최소 권한·단기 토큰으로, 로그는 변조 불가(WORM) 저장소로 이중 보관한다. 또한 "로그 수집이 갑자기 멈춘 호스트"는 그 자체로 높은 우선순위 경보여야 한다(T1562 방어 회피).
]

#note("PCAP 보관과 개인정보")[
  전체 패킷과 메타데이터에는 개인정보가 포함될 수 있다. 수집 목적·범위·보존 기간을 내부 규정으로 정하고, 접근 권한과 열람 기록을 관리해야 한다. 특히 TLS 복호화 프록시의 로그와 PCAP은 민감도가 매우 높다.
]

== 요약

- 탐지·대응은 예방이 뚫린 뒤의 방어선이며, 목표는 공격자의 체류 시간을 줄이는 것이다.
- 플로우·메타데이터·PCAP은 해상도와 비용이 다르며, 위협 모델에 맞춰 수집 지점을 정한다.
- Zeek는 프로토콜 메타데이터와 스크립트 기반 탐지의 핵심 도구다.
- JA4+ 지문과 비콘 통계는 암호화 트래픽에서도 유효한 탐지 신호지만 단독 판정 근거는 아니다.
- SIEM의 성패는 정규화 파이프라인에 달려 있고, Sigma와 Detection-as-Code로 규칙을 관리한다.
- SOAR는 보강은 전부, 되돌리기 쉬운 조치는 자동, 영향이 큰 조치는 사람 승인으로 설계한다.
- 경보 피로는 규칙을 줄이고 위험 기반 경보로 바꿔 해결하며, 관제 인프라 자체를 최고 등급 자산으로 보호한다.

#exercises(
  [인터넷 경계에만 센서가 있는 조직에서 탐지할 수 없는 ATT&CK 기법 다섯 가지를 들고, 필요한 추가 수집 지점을 제안하라.],
  [`ch58-beacon` 의 점수 함수가 지터 50%인 비콘에서 어떻게 동작하는지 예측하고, 탐지를 개선할 추가 특징(데이터 크기 일관성 등)을 설계하라.],
  [위 Sigma 규칙을 Suricata eve.json의 dns 이벤트에 맞게 logsource와 필드를 바꿔 다시 작성하라.],
  [SOAR 플레이북에서 자동 격리를 허용할 자산과 사람 승인이 필요한 자산을 구분하는 기준을 제시하라.],
  [하루 경보 5,000건, 진양성 1%인 SOC의 개선 계획을 지표(MTTA, 진양성 비율) 목표와 함께 작성하라.],
)
