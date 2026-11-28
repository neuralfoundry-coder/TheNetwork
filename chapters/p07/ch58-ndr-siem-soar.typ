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


=== 로그 읽기: conn_state와 history

conn.log는 모든 분석의 출발점이다. 특히 `conn_state` 와 `history` 두 필드는 TCP 상태 기계를 한 줄로 요약해 주므로 스캔·차단·비정상 종료를 패킷 없이 판별하게 해 준다.

#table(
  columns: (auto, 1fr, 1fr),
  [conn_state], [의미], [보안 해석],
  [S0], [SYN만 보이고 응답 없음], [스캔, 죽은 C2 목적지, 방화벽 무응답 차단],
  [REJ], [SYN에 RST 응답], [닫힌 포트 스캔, 내부 수평 이동 시도],
  [SF], [정상 수립·정상 종료], [대부분의 정상 연결. 바이트 수와 지속 시간을 봐야 함],
  [RSTO / RSTR], [수립 후 발신·응답 측 RST], [IPS 차단, 애플리케이션 오류],
  [SH / SHR], [한쪽 SYN(또는 SYN-ACK)과 FIN만 보임], [비대칭 라우팅, 센서 누락 — 수집 품질 문제의 신호],
  [OTH], [핸드셰이크 없이 중간부터 관찰], [센서 재시작, 장기 연결],
)

`history` 는 연결 중 관찰된 이벤트를 문자로 기록한다. 대문자는 발신 측, 소문자는 응답 측이다. `ShADadFf` 는 정상적인 3-way 핸드셰이크, 데이터 교환, 양쪽 FIN이다. `Sr` 이 수백 개 목적지에 반복되면 포트 스캔이고, `ShADadR` 처럼 데이터 교환 직후 발신 측 RST가 반복되면 클라이언트가 응답을 확인한 뒤 강제로 끊는 도구일 수 있다. 같은 쌍에서 `missed_bytes` 가 0이 아니면 센서가 패킷을 놓친 것이므로 그 연결로는 결론을 내리지 않는다.

헌팅의 첫 단계는 대개 명령줄이다. `zeek-cut` 은 TSV 로그에서 필드를 골라 준다.

```sh
# 외부로 나간 연결 중 응답 바이트가 큰 상위 목적지(유출 후보)
$ zcat conn.*.log.gz | zeek-cut id.orig_h id.resp_h resp_bytes orig_bytes \
  | awk '$1 ~ /^10\./ && $2 !~ /^10\./ {up[$1" "$2]+=$4} END {for (k in up) print up[k], k}' \
  | sort -rn | head -20

# uid 하나로 한 연결의 모든 로그 모으기
$ grep -h CHhAvVGS1DHFjwGM9 conn.log dns.log ssl.log files.log
```

운영 환경에서는 TSV 대신 JSON 출력(`redef LogAscii::use_json = T;`)을 쓰고, 로그를 Kafka로 직접 보내는 플러그인이나 Filebeat·Vector 같은 전송기로 SIEM에 보낸다. 로그 회전 주기(기본 1시간)와 시계 동기화(NTP)를 센서 단위로 감시해야 한다. 시계가 수 분 틀어진 센서는 상관 분석에서 사건 순서를 뒤집는다.

=== dns.log·ssl.log·x509.log로 보는 C2

C2 인프라는 세 로그에 서로 다른 흔적을 남긴다.

- *dns.log*: 신규 등록 도메인, 짧은 TTL(60초 이하)과 빠르게 바뀌는 A 레코드(fast-flux), 무작위처럼 보이는 레이블(DGA), 응답이 없는 대량 `NXDOMAIN`(DGA가 아직 등록되지 않은 후보를 순회하는 중), 비정상적으로 많은 `TXT`·`NULL` 질의(터널링).
- *ssl.log*: SNI가 없는 TLS, SNI와 인증서 SAN 불일치, 일반 브라우저와 다른 JA4, 서버 존에서 나가는 드문 ALPN. TLS 1.3에서는 인증서가 암호화되므로 Zeek는 서버 인증서를 보지 못하고 `established` 와 SNI·JA4·JA4S 정도만 남는다는 점을 기억하자.
- *x509.log*: TLS 1.2 이하 또는 내부 가로채기 프록시 구간에서 보이는 인증서. 유효기간이 비정상적으로 길거나(10년 이상), 주체가 `CN=localhost` 같은 기본값이거나, 공격 프레임워크의 기본 인증서 일련번호·주체와 일치하는 것이 대표적 신호다.

여기에 *ECH(Encrypted Client Hello)* 가 보급되면 SNI도 숨겨진다. ECH가 적용된 연결에서는 바깥 ClientHello에 공용 이름(예: CDN 공용 프런트 도메인)만 보이므로, SNI 기반 정책과 탐지는 DNS(특히 HTTPS RR 조회)와 IP·JA4 신호로 옮겨 가야 한다. ECH의 프로토콜 측면은 TLS를 다룬 장을 참고하라.

=== Zeek 운영: 버전, 클러스터, 패키지

Zeek는 매년 여름 장기 지원(LTS) 버전과 그 사이의 기능 버전을 낸다. 2025년 8월 공개된 *Zeek 8.0* 이 LTS이며, 이후 8.1·8.2 기능 버전이 나왔고 차기 LTS인 9.0이 2026년 8월 공개 예정으로 발표되었다. 운영 센서에는 LTS를, 새 분석기를 시험하는 랩에는 기능 버전을 쓰는 것이 일반적이다. 8.0부터 C++20 컴파일러가 필요하고, 클러스터 통신 백엔드로 기존 Broker 외에 ZeroMQ를 선택할 수 있다.

10Gbps 이상 구간에서는 단일 프로세스로 부족하므로 AF_PACKET이나 PF_RING으로 흐름 단위 부하 분산을 하고 여러 워커를 띄운다. 같은 흐름의 양방향 패킷이 같은 워커로 가야 하므로 대칭 해시를 쓴다. 패키지 관리자 `zkg` 로 커뮤니티 분석기와 스크립트를 설치한다.

```sh
$ zkg install zeek/foxio/ja4          # JA4+ 지문을 ssl.log 등에 추가
$ zkg install zeek/corelight/zeek-community-id
$ zeekctl deploy                      # 클러스터 설정 반영
$ zeekctl netstats                    # 워커별 수신·드롭 패킷 확인
```

== Suricata: 시그니처와 메타데이터의 결합

Suricata는 시그니처 기반 IDS/IPS이면서 Zeek와 비슷한 프로토콜 메타데이터(eve.json의 `flow`, `dns`, `tls`, `http`, `fileinfo`)도 만든다. Zeek가 "무엇이 일어났는가"를 기록하는 데 강하다면 Suricata는 "알려진 나쁜 것과 일치하는가"를 빠르게 판정하는 데 강하다. 많은 조직이 두 엔진을 같은 패킷 브로커 출력에 나란히 붙이고, Community ID로 두 로그를 연결한다.

```text
# 서버 존에서 SNI 없는 TLS 1.3 클라이언트 — 헌팅용 낮은 우선순위
alert tls 10.30.0.0/16 any -> $EXTERNAL_NET 443 (msg:"TN 서버존 SNI 없는 TLS";
  flow:established,to_server; tls.sni; absent;
  classtype:policy-violation; priority:3; sid:9058001; rev:1;)

# JA4 지문 일치(Suricata 7 이상, ja4 기능 활성화 필요)
alert tls $HOME_NET any -> $EXTERNAL_NET any (msg:"TN 알려진 C2 프레임워크 JA4";
  flow:established,to_server; ja4.hash; content:"t13d190900_9dc949149365_97f8aa674fd9";
  classtype:trojan-activity; priority:1; sid:9058002; rev:1;
  metadata:attack_target Server, mitre_technique_id T1071_001;)

# DNS 터널링 의심: 매우 긴 질의 이름
alert dns $HOME_NET any -> any 53 (msg:"TN 긴 DNS 질의 이름";
  dns.query; bsize:>120;
  threshold:type both, track by_src, count 20, seconds 60;
  classtype:bad-unknown; sid:9058003; rev:1;)
```

`absent` 키워드는 Suricata 8에서 도입된 것으로, 7 버전에서는 같은 의도를 `tls.sni; content:!"."` 같은 우회 방식이나 Lua로 표현해야 한다. 규칙의 JA4 값은 예시이며, 실제 운영에서는 위협 인텔 피드나 FoxIO의 JA4 DB에서 가져온 값을 쓰고 정상 도구와의 충돌을 백테스트한다. 버전마다 키워드 지원이 다르므로 규칙 저장소의 CI에서 운영 중인 Suricata 버전으로 `suricata -T` 문법 검사를 돌려야 한다.

#note("규칙 세트 관리")[
  ET Open 같은 공개 규칙 세트는 수만 개 규칙을 담고 있다. 전부 켜면 경보 피로가 오고, 전부 끄면 쓸모가 없다. `suricata-update` 로 규칙 원천을 관리하면서 `disable.conf`·`modify.conf` 로 자기 환경에 맞지 않는 범주(예: 운영하지 않는 프로토콜, 오래된 익스플로잇)를 끄고, IPS 모드에서는 `drop` 으로 바꿀 규칙을 소수의 고신뢰 규칙으로 한정한다.
]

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


JA4+의 라이선스도 실무에서 확인해야 한다. *JA4(TLS 클라이언트) 자체는 BSD 3-Clause* 로 자유롭게 쓸 수 있지만, JA4S·JA4H·JA4X·JA4SSH·JA4T 등 나머지는 *FoxIO License 1.1* 로, 내부 업무·연구 목적 사용은 허용되나 이를 상용 제품에 넣어 판매하려면 FoxIO의 OEM 라이선스가 필요하다. 사내 SOC에서 Zeek 패키지로 쓰는 것과 자사 보안 제품에 탑재하는 것은 다른 문제다.

=== 지문 너머: 암호화 트래픽 분석(ETA)

지문은 핸드셰이크 한 번을 본다. *암호화 트래픽 분석(Encrypted Traffic Analytics)* 은 연결 전체의 모양을 본다. 페이로드는 읽을 수 없어도 다음 특징은 남는다.

#table(
  columns: (auto, 1fr, 1fr),
  [특징], [측정 방법], [탐지 예],
  [SPLT(패킷 길이·도착 간격 순서열)], [연결 초반 N개 패킷의 크기와 시간 간격], [웹 브라우징 대 터널 대 대화형 셸 구분],
  [바이트 분포], [방향별 바이트 비율, 업로드 대 다운로드], [업로드가 다운로드보다 훨씬 큰 장기 연결 = 유출 후보],
  [연결 지속 시간·재사용], [단일 장기 연결 대 짧은 연결 반복], [장기 세션 C2, 웹소켓 기반 C2],
  [인증서·핸드셰이크 메타데이터], [JA4/JA4S/JA4X, 인증서 수명], [공격 도구 기본 설정],
  [타이밍 패턴], [키 입력 간격과 같은 작은 패킷의 리듬], [JA4SSH로 SSH 역방향 셸·대화형 세션 식별],
)

JA4SSH는 이 접근의 좋은 예다. SSH 패킷 크기의 최빈값과 방향별 패킷 수를 일정 패킷 구간마다 기록한다. 사람이 타이핑하는 대화형 세션은 클라이언트 측 작은 패킷(키 입력 하나가 하나의 암호화 패킷)이 많고, 파일 전송은 큰 패킷이 한 방향으로 쏠리며, *역방향 셸* 은 서버 쪽에서 키 입력 패턴이 나타난다. 내부 서버가 외부로 SSH를 열었는데 그 안에서 "서버가 타이핑하는" 모양이 보이면 강한 신호다.

머신러닝 기반 NDR 제품은 이런 특징을 모아 분류기를 학습한다. 효과는 있지만 두 가지를 경계해야 한다. 첫째, 모델이 "왜" 경보를 냈는지 설명하지 못하면 분석가가 판정할 수 없다. 좋은 제품은 경보와 함께 근거 특징(예: "간격 MAD 0.8초, 72시간 동안 4,310회, 응답 크기 일정")을 보여 준다. 둘째, 학습 기간에 이미 침해가 있었다면 그 행위가 '정상'으로 학습된다. 기준선 학습 전에 위협 헌팅으로 환경을 한 번 청소하는 것이 원칙이다.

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


=== 비콘 통계를 더 깊게

`ch58-beacon` 은 간격의 규칙성 하나만 본다. RITA 계열 도구는 여러 독립 점수를 곱하거나 평균해 확신을 높인다.

#table(
  columns: (auto, 1fr, 1fr),
  [특징], [계산], [직관],
  [간격 왜도(Bowley skewness)], [사분위수 $(Q_3 + Q_1 - 2 Q_2) / (Q_3 - Q_1)$], [0에 가까우면 대칭적 지터, 즉 기계적 주기],
  [간격 MAD], [중앙값으로부터의 절대 편차의 중앙값], [작을수록 규칙적],
  [연결 수], [관측 창 대비 연결 횟수], [24시간에 수백 회 이상이면 자동화된 통신],
  [데이터 크기 왜도·MAD], [연결별 바이트의 분포], [명령 없음 응답은 크기가 거의 같다],
  [관측 창 커버리지], [연결이 관측된 시간대의 비율], [사람은 근무 시간, 비콘은 24시간 고르게],
)

데이터 크기 일관성은 특히 강력하다. 명령이 없을 때 C2 서버는 같은 크기의 "대기" 응답을 돌려주므로, 간격에 지터가 50%여도 응답 바이트는 거의 일정하다. 반대로 정상 소프트웨어 업데이트 확인, 텔레메트리 에이전트, 모니터링 폴링도 정확히 같은 모양이다. 그래서 비콘 탐지의 실무 성능은 *허용목록의 품질* 이 좌우한다. 조직은 최초 도입 때 상위 수백 개 비콘 쌍을 분류해 허용목록을 만들고, 이후에는 *새로 등장한* 비콘 쌍만 검토한다.

공격자의 회피 기법도 알아야 탐지를 설계할 수 있다. 정상 클라우드 서비스(협업 도구 API, 저장소 서비스)를 C2 채널로 쓰는 *도메인 프론팅과 정상 서비스 악용* 은 목적지 평판을 무력화한다(T1102). 이 경우 목적지 단위가 아니라 *출발지 프로세스 단위* 로 봐야 하므로 EDR의 프로세스-네트워크 이벤트와 결합이 필요하다. "서버의 `rundll32.exe` 나 `python` 이 협업 도구 API에 규칙적으로 접속한다"는 사실은 네트워크만으로는 보이지 않는다.

=== DNS 터널링과 유출 탐지

DNS는 거의 모든 네트워크에서 허용되므로 C2와 유출 경로로 자주 쓰인다(T1071.004, T1048). 탐지 신호는 다음과 같다.

+ 한 상위 도메인(eTLD+1) 아래의 *고유 하위 레이블 수* 가 시간당 수백 개 이상.
+ 레이블의 *엔트로피* 가 높고(Base32·Base64 인코딩), 길이가 일정하게 길다.
+ `TXT`, `NULL`, `CNAME` 질의 비율이 해당 호스트의 평소보다 크게 높다.
+ 질의 바이트 총량: 정상 호스트는 하루 DNS 질의 바이트가 수십 KB 수준인데 수 MB를 넘는다.

```sh
# 상위 도메인별 고유 하위 레이블 수(dns.log, 1일치)
$ zeek-cut query < dns.log \
  | awk -F. 'NF>=3 {d=$(NF-1)"."$NF; sub("\\."d"$","",$0); s[d][$0]=1}
             END {for (d in s) print length(s[d]), d}' \
  | sort -rn | head
```

DoH(DNS over HTTPS)를 단말이 직접 쓰면 이 가시성은 사라진다. 그래서 기업망에서는 사내 리졸버만 허용하고 알려진 공용 DoH 엔드포인트로의 443 연결을 차단·탐지하며, 관리형 브라우저 정책으로 DoH를 사내 리졸버로 고정하는 것이 일반적이다.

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


=== SIEM 아키텍처의 선택지

SIEM은 지난 10년 동안 "한 제품이 수집·저장·탐지·검색을 모두 하는" 형태에서 계층을 분리하는 형태로 변해 왔다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [유형], [구조], [장점], [주의점],
  [전통 온프레미스 SIEM], [수집·인덱싱·검색이 한 클러스터], [통제와 데이터 주권, 성숙한 규칙], [수집량 기반 라이선스, 확장 시 하드웨어 비용],
  [클라우드 네이티브 SIEM], [SaaS 형태(예: Microsoft Sentinel, Google SecOps)], [빠른 도입, 탄력적 확장, 내장 연동], [수집·보존 비용, 리전·국외 이전 검토],
  [보안 데이터 레이크 + 탐지 계층], [OCSF 형태로 객체 저장소(Parquet)에 저장, 위에 질의·탐지 엔진], [저장 비용 절감, 장기 보존, 도구 교체 용이], [실시간 탐지 지연, 직접 운영 역량 필요],
  [데이터 파이프라인 전처리], [수집 전 단계에서 필터·축약·라우팅(Cribl, Vector 등)], [불필요한 로그를 SIEM 전에 걸러 비용 절감], [잘못 걸러낸 필드는 조사 때 돌아오지 않음],
)

실무에서는 *핫 계층(SIEM, 30–90일, 실시간 탐지)* 과 *콜드 계층(데이터 레이크, 1년 이상, 조사·헌팅)* 을 함께 쓰는 하이브리드가 흔하다. 국내 금융·공공 분야는 클라우드 SIEM 도입 시 클라우드 보안인증(CSAP)이나 금융권 클라우드 이용 절차, 국외 이전 요건을 먼저 확인해야 한다.

=== OCSF 이벤트의 모양

OCSF는 이벤트를 *범주(category) → 클래스(class) → 활동(activity)* 으로 분류하고, 클래스마다 공통 필드와 프로필(장치, 클라우드, 보안 통제 등)을 정의한다. 네트워크 활동은 범주 4(Network Activity) 아래 Network Activity(4001), DNS Activity(4003), HTTP Activity(4002) 같은 클래스로 표현된다. Zeek conn.log 한 줄을 OCSF로 바꾸면 대략 다음과 같다.

```json
{
  "category_uid": 4, "class_uid": 4001, "activity_id": 6,
  "type_uid": 400106, "time": 1764288000000,
  "src_endpoint": { "ip": "10.30.4.17", "port": 51544 },
  "dst_endpoint": { "ip": "203.0.113.50", "port": 443 },
  "connection_info": { "protocol_name": "tcp", "uid": "CHhAvVGS1DHFjwGM9" },
  "traffic": { "bytes_out": 1840, "bytes_in": 412, "packets_out": 9 },
  "metadata": { "product": { "name": "Zeek" }, "version": "1.6.0" }
}
```

`type_uid` 는 `class_uid × 100 + activity_id` 로 계산되므로 질의에서 클래스와 활동을 한 번에 거를 수 있다. 위 예의 activity_id 6은 Traffic(트래픽 보고)이다. OCSF는 2024년 Linux Foundation 산하로 옮겨 간 뒤에도 빠르게 개정되어 2026년 중반 기준 1.9 버전까지 나왔다. Amazon Security Lake와 AWS Security Hub 등 여러 제품이 서로 다른 OCSF 버전을 지원하므로, 매핑 코드에는 `metadata.version` 을 반드시 남기고 버전 간 필드 변경을 파이프라인 테스트로 확인한다. 위 JSON의 필드 값은 설명용이며 실제 매핑은 해당 버전 스키마(schema.ocsf.io)로 검증해야 한다.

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


=== Sigma 규칙을 질의로 변환하기

Sigma 규칙은 그 자체로 실행되지 않는다. *sigma-cli* 는 *pySigma* 라이브러리 위에서 동작하는 명령줄 도구로, 대상 SIEM별 *백엔드* 와 필드 이름을 바꾸는 *처리 파이프라인* 을 조합해 질의를 만든다.

```sh
$ pip install sigma-cli
$ sigma plugin install splunk          # 백엔드 플러그인
$ sigma plugin install elasticsearch
$ sigma plugin install kusto           # Microsoft Sentinel·Defender KQL

$ sigma convert -t splunk -p splunk_cim rules/zeek_dns_external.yml
$ sigma convert -t esql -p ecs_zeek_beats rules/zeek_dns_external.yml
$ sigma check rules/                   # 문법·메타데이터 검사(CI 단계)
```

파이프라인 선택이 결과의 정확도를 좌우한다. 규칙의 `id.orig_h` 는 Zeek 원본 필드 이름이고, ECS 환경에서는 `source.ip`, Splunk CIM에서는 `src` 가 된다. 조직 고유 필드가 있으면 자체 파이프라인 YAML을 만들어 `-p` 로 여러 개를 겹쳐 적용한다. 변환된 질의는 반드시 실제 데이터에서 실행해 결과가 0건이 아닌지(규칙이 존재하지 않는 필드를 보고 있지 않은지) 확인한다. "한 번도 울리지 않는 규칙"의 상당수는 위협이 없어서가 아니라 필드 이름이 틀려서다.

=== 같은 탐지, 세 가지 질의 언어

앞의 "서버 존에서 외부 DNS 직접 질의"를 각 플랫폼의 질의로 직접 쓰면 다음과 같다. 헌팅 때는 이렇게 직접 질의를 쓰고, 검증된 것을 Sigma 규칙으로 승격하는 흐름이 흔하다.

```text
// KQL (Microsoft Sentinel, ASIM 정규화 DNS 함수 사용)
_Im_Dns(starttime=ago(1d))
| where ipv4_is_in_range(SrcIpAddr, "10.30.0.0/16")
| where DstIpAddr !in ("10.0.0.53", "10.0.1.53")
| summarize Queries=count(), Domains=dcount(DnsQuery) by SrcIpAddr, DstIpAddr
| order by Queries desc
```

```text
// SPL (Splunk, Network_Resolution 데이터 모델)
| tstats count dc(DNS.query) as domains from datamodel=Network_Resolution
    where DNS.src="10.30.0.0/16" NOT DNS.dest IN ("10.0.0.53","10.0.1.53")
    by DNS.src DNS.dest
| sort - count
```

```text
// ES|QL (Elastic, ECS 필드)
FROM logs-zeek.dns-*
| WHERE @timestamp > NOW() - 1 day
  AND CIDR_MATCH(source.ip, "10.30.0.0/16")
  AND NOT destination.ip IN ("10.0.0.53", "10.0.1.53")
| STATS queries = COUNT(*), domains = COUNT_DISTINCT(dns.question.name)
    BY source.ip, destination.ip
| SORT queries DESC
```

세 질의는 문법이 다르지만 구조가 같다. *원천 선택 → 필터 → 개체별 집계 → 정렬* 이다. 비콘이나 유출처럼 통계가 필요한 탐지는 이 집계 단계에서 표준편차·백분위수 같은 함수를 쓰는데, 대량 데이터에서는 SIEM 질의보다 데이터 레이크의 배치 작업(예: 매시간 Spark·DuckDB 작업이 비콘 점수를 계산해 결과만 SIEM에 넣기)이 비용 면에서 유리하다.

== 탐지 엔지니어링

=== 수명주기

#fig("/figures/p07/ch58-detection-lifecycle.svg", [탐지 엔지니어링 수명주기])

탐지 규칙은 한 번 쓰고 끝나는 산출물이 아니라 *제품* 이다. 요구가 있고, 시험이 있고, 운영 지표가 있고, 수명이 다하면 폐기된다. 각 단계의 핵심 질문은 다음과 같다.

+ *요구 수집*: 이 탐지가 왜 필요한가? 최근 위협 인텔(예: KISA·금융보안원 공지의 공격 그룹 TTP), 자체 사고의 교훈, ATT&CK 커버리지 공백, 레드팀 결과가 원천이다.
+ *가설과 데이터 확인*: 이 행위를 보려면 어떤 로그의 어떤 필드가 필요한가? 그 로그가 실제로 수집되고 파싱되는가? 이 단계에서 "데이터가 없다"는 결론이 나면 규칙이 아니라 수집 요구가 산출물이다.
+ *규칙 작성*: 가장 넓은 원천에서 동작하는 형식(Sigma)을 먼저, 엔진 고유 기능이 필요하면 Zeek 스크립트나 Suricata 규칙을 쓴다. 런북(분석가가 경보를 받았을 때 무엇을 확인하는가)을 함께 쓴다.
+ *시험*: 양성 시험(공격 에뮬레이션이나 기록된 샘플에서 울리는가), 음성 시험(정상 데이터에서 조용한가), *백테스트*(과거 30일 데이터에 돌리면 몇 건이 나오는가).
+ *배포*: 처음에는 `status: experimental` 로 경보 대신 위험 점수 신호로 배포하고, 진양성 비율이 확인되면 안정 단계로 올린다.
+ *측정과 튜닝*: 규칙별 경보량, 진양성 비율, 평균 처리 시간을 대시보드로 본다. 예외를 추가할 때는 이유와 만료일을 함께 기록한다. 만료 없는 예외는 공격자가 숨을 자리가 된다.
+ *폐기*: 원천 로그가 사라졌거나, 기법이 더 이상 관찰되지 않거나, 더 나은 규칙이 생긴 경우.

=== 규칙 시험 자동화

Detection-as-Code의 CI는 대략 다음과 같다. 핵심은 *양성 샘플을 규칙과 같은 저장소에 두는 것* 이다.

```yaml
# .github/workflows/detections.yml (개념 예)
name: detections
on: [pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: pip install sigma-cli && sigma plugin install esql
      - run: sigma check rules/
      - name: 변환 가능성 검사
        run: sigma convert -t esql -p ecs_zeek_beats rules/ > /dev/null
      - name: 양성·음성 샘플 시험
        run: python tools/replay.py --rules rules/ --samples tests/ --expect tests/expect.yml
      - name: 네트워크 규칙 문법
        run: |
          suricata -T -S suricata/local.rules -c ci/suricata.yaml
          zeek -a zeek/local-tn.zeek
```

`tools/replay.py` 같은 도구는 저장된 JSON 로그 샘플을 임시 인덱스에 넣고 변환된 질의를 실행해 기대 결과와 비교한다. PCAP 샘플이 있으면 `zeek -r sample.pcap local-tn.zeek` 와 `suricata -r sample.pcap` 로 네트워크 규칙도 같은 방식으로 시험한다. 샘플 PCAP은 직접 만든 랩 트래픽이나 공개 학습용 데이터셋을 쓰고, 실제 고객 트래픽은 개인정보 문제로 저장소에 넣지 않는다.

=== ATT&CK 커버리지를 정직하게 측정하기

ATT&CK 커버리지는 경영진 보고에 자주 등장하지만 쉽게 부풀려진다. "T1071에 대한 규칙이 있다"는 것과 "T1071을 실제로 탐지한다"는 것은 다르다. T1071(애플리케이션 계층 프로토콜)은 HTTP, DNS, 메일 등 여러 하위 기법과 수많은 구현을 포함하기 때문이다. 정직한 측정은 다음 세 층을 구분한다.

#table(
  columns: (auto, 1fr, 1fr),
  [층], [질문], [도구·근거],
  [데이터 커버리지], [이 기법을 볼 수 있는 데이터 원천이 수집되는가], [ATT&CK 데이터 원천(Data Components) 매핑, DeTT&CT],
  [규칙 커버리지], [이 기법을 겨냥한 규칙이 배포되어 있는가], [규칙 태그 집계, ATT&CK Navigator 레이어],
  [검증된 탐지], [에뮬레이션으로 실제 경보가 발생했는가], [Atomic Red Team, CALDERA, 퍼플팀 결과(51장)],
)

Navigator 레이어에 세 층을 서로 다른 색으로 칠하면 "규칙은 있는데 데이터가 없는" 칸과 "데이터는 있는데 규칙이 없는" 칸이 드러난다. 목표는 모든 칸을 칠하는 것이 아니다. 조직의 위협 모델에서 우선순위가 높은 공격 그룹의 TTP를 먼저 검증된 탐지로 만든다. NDR이 기여하는 칸은 주로 정찰(T1046 네트워크 서비스 스캔), 수평 이동(T1021 원격 서비스), C2(T1071, T1572 프로토콜 터널링, T1573 암호화 채널), 유출(T1041, T1048)이다.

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


=== 사례 흐름: 엣지 장비 침해에서 봉쇄까지

다음은 가상의 사건을 따라가며 NDR·SIEM·SOAR가 어떻게 맞물리는지 보여 준다. 공격 기법은 공개 보고서에 반복적으로 등장하는 일반적 패턴만 사용했다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [단계], [공격자 행위], [탐지 신호], [대응],
  [초기 침투], [VPN 장비 취약점 악용(T1190)], [장비 자체 로그는 공격자가 지움. NDR: VPN 장비가 처음 보는 외부 IP로 아웃바운드 TLS], [신규 외부 목적지 위험 점수 +20],
  [정찰], [장비에서 내부망 스캔(T1046)], [conn.log: VPN 장비 출발 `S0`/`REJ` 수백 건, 다수 목적지 포트 445·3389·22], [스캔 규칙 경보, 위험 점수 누적 → 임계 초과],
  [수평 이동], [탈취 계정으로 서버 SSH·RDP(T1021)], [IdP 로그: 평소 없는 계정-호스트 쌍. NDR: 장비→서버 SSH 신규 쌍], [SOAR 보강: CMDB에서 장비 소유자, IdP에서 계정 최근 활동],
  [C2], [서버에 임플란트 설치, 5분 간격 비콘(T1071.001)], [비콘 점수 상위, 목적지 도메인 등록 9일, JA4가 서버의 정상 클라이언트와 불일치], [플레이북: 도메인 차단(TTL 24h), 서버는 tier1이라 자동 격리],
  [유출 시도], [압축 파일을 HTTPS로 업로드(T1041)], [방향별 바이트 비율 급변, 업로드 수백 MB], [격리 이후 차단 확인, PCAP 링 버퍼 보존],
)

이 흐름에서 눈여겨볼 점이 셋 있다. 첫째, *어느 단일 신호도 결정적이지 않았다.* 각 신호는 위험 점수로 쌓였고, 개체(VPN 장비, 계정, 서버)를 잇는 상관 분석이 사건을 만들었다. 둘째, *EDR이 없는 엣지 장비* 에서 시작된 침해를 처음 본 것은 네트워크였다. 셋째, 봉쇄 후에도 일이 끝나지 않는다. VPN 장비의 펌웨어 무결성 검사, 노출된 계정의 자격 증명 전면 교체, 같은 JA4·도메인·인증서를 쓰는 다른 호스트에 대한 *소급 헌팅* 이 이어진다. 데이터 레이크에 1년치 메타데이터가 있어야 이 소급 헌팅이 가능하다.

=== 사례 관리와 증거 보존

SOAR의 또 다른 절반은 *사례 관리* 다. 경보는 사건(case)으로 묶이고, 사건에는 타임라인, 관련 개체, 수행한 조치, 증거 목록이 남는다. 이 기록은 사후 보고, 법적 신고, 보험 청구, 재발 방지 검토의 근거가 된다. 증거 보존은 다음을 지킨다.

- PCAP·로그 추출본에는 해시(SHA-256)를 계산해 사건에 기록하고, 원본은 변경 불가 저장소에 둔다.
- 누가 언제 어떤 증거를 열람·추출했는지 접근 기록을 남긴다(관리 연속성).
- 시각은 모두 UTC와 현지 시각을 함께 기록하고, 센서·서버의 NTP 상태를 증거와 함께 남긴다.
- 격리 전에 휘발성 데이터(메모리, 활성 연결)를 수집할지 판단한다. 자동 격리 플레이북에 EDR의 메모리 수집 단계를 넣을 수 있다.

== XDR과 NDR의 위치

XDR(Extended Detection and Response)은 EDR을 중심으로 네트워크·메일·ID·클라우드 원천을 같은 업체 플랫폼에서 통합 분석하는 접근이다. 통합의 장점은 맥락 연결이 자연스럽고 대응 조치가 일관된다는 것, 단점은 업체 종속과 원천 다양성의 제약이다. 오픈 XDR은 서드파티 원천을 받아들이는 방향이다. 어느 쪽이든 *EDR을 설치할 수 없는 자산* (네트워크 장비, OT, IoT, 레거시 서버, 협력사 단말)의 가시성은 NDR이 담당해야 한다. 2024–2025년 통신사 침해 사례(60장)에서 라우터와 리눅스 서버에 숨은 백도어는 EDR이 없거나 보지 못하는 영역이었다.


NDR·EDR·XDR·SIEM의 차이를 정리하면 다음과 같다.

#table(
  columns: (auto, 1fr, 1fr, 1fr, 1fr),
  [구분], [NDR], [EDR], [XDR], [SIEM],
  [주 데이터], [패킷·플로우·메타데이터], [프로세스·파일·레지스트리·네트워크 이벤트], [EDR + 메일·ID·클라우드·네트워크], [모든 로그],
  [에이전트], [불필요(센서)], [필요], [대부분 필요], [원천별 수집기],
  [강점], [우회 어려움, 무에이전트 자산], [프로세스 맥락, 즉시 격리], [통합 맥락·일관 대응], [장기 보존, 규정 준수, 전사 상관],
  [약점], [암호화, 프로세스 맥락 없음], [설치 불가 자산, 공격자의 무력화], [업체 종속], [탐지 품질은 파이프라인과 규칙에 좌우],
  [대응 수단], [방화벽·NAC 연동 차단, TCP RST], [프로세스 종료, 호스트 격리], [교차 원천 조치], [SOAR를 통한 간접 대응],
)

이 구분은 시장에서 점점 흐려지고 있다. SIEM 업체는 XDR 기능을, XDR 업체는 데이터 레이크와 SIEM 기능을 흡수하고 있다. 제품 이름보다 *어떤 원천을 어느 해상도로 얼마나 오래 보존하고, 대응 조치를 어디서 실행하는가* 를 기준으로 평가하는 편이 정확하다.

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


#note("침해사고 신고 의무와 관제 체계")[
  정보통신망법은 정보통신서비스 제공자에게 침해사고 발생 시 과학기술정보통신부장관 또는 한국인터넷진흥원(KISA)에 신고할 의무를 지운다. 2024년 8월 14일 시행된 개정으로 "즉시" 신고가 *침해사고를 알게 된 때부터 24시간 이내* 신고로 구체화되었고, 이후 추가로 확인된 사항은 확인 시점부터 24시간 이내에 보완 신고해야 한다. 2026년 3월에는 신고 지연 시 과태료를 가중하는 등의 추가 개정안이 국회를 통과했으나, 이 책을 쓰는 시점에 정확한 시행일은 국가법령정보센터에서 확인해야 한다. 개인정보 유출이 함께 있으면 개인정보보호법에 따른 개인정보보호위원회 신고·정보주체 통지가 별도로 필요하고, 금융회사는 전자금융거래법에 따라 금융당국 보고 체계를 따른다. SOAR 플레이북에는 이런 *규제 시계* 를 넣어 두어야 한다. 사건이 특정 심각도에 도달하면 "인지 시각"을 기록하고 신고 담당자에게 24시간 기한 타이머를 건 업무를 자동 생성하는 식이다. 법적 판단이 필요한 "인지" 시점은 사람이 확정하되, 기록은 시스템이 남긴다.
]

#practice("금융권 위협 정보 공유")[
  금융보안원은 금융권 통합 보안관제와 함께 *금융ISAC* 을 운영해 회원사 간 위협 정보(악성 IP·도메인, 악성코드 해시, 공격 그룹 TTP)를 공유한다. KISA도 C-TAS(사이버 위협 정보 분석·공유 시스템)로 민간에 위협 정보를 배포한다. 공유 지표를 SIEM에 바로 넣으면 IP·도메인 같은 '쉽게 바뀌는' 지표만 쌓이기 쉽다. 성숙한 조직은 받은 지표를 ① 자동으로 SIEM 위협 인텔 목록과 DNS 차단 목록에 TTL을 두고 반영하고 ② 함께 받은 TTP 설명은 탐지 엔지니어링 요구로 등록해 Sigma·Suricata 규칙으로 만든 뒤 ③ 자체 탐지 결과(새로 발견한 C2 도메인, JA4 등)를 다시 공유 체계에 돌려준다. STIX/TAXII 형식을 지원하는 공유 채널이면 이 흐름을 SOAR로 자동화하기 쉽다.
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
- conn_state·history, dns/ssl/x509 로그를 uid로 엮으면 패킷 없이도 스캔·C2·유출의 흔적을 재구성할 수 있다.
- Suricata는 알려진 위협의 빠른 판정, Zeek는 행위 기록에 강하며 Community ID로 둘을 연결한다.
- 암호화 트래픽 분석은 SPLT·바이트 비율·JA4SSH 같은 연결 모양을 보며, ECH 확산으로 SNI 의존 탐지는 줄여야 한다.
- 탐지 규칙은 요구→시험→배포→측정→폐기의 수명주기를 가진 제품이며, ATT&CK 커버리지는 데이터·규칙·검증의 세 층으로 정직하게 측정한다.
- 침해사고는 인지 후 24시간 이내 KISA 등에 신고해야 하므로 규제 시계를 플레이북에 넣는다.
- 경보 피로는 규칙을 줄이고 위험 기반 경보로 바꿔 해결하며, 관제 인프라 자체를 최고 등급 자산으로 보호한다.

#exercises(
  [인터넷 경계에만 센서가 있는 조직에서 탐지할 수 없는 ATT&CK 기법 다섯 가지를 들고, 필요한 추가 수집 지점을 제안하라.],
  [`ch58-beacon` 의 점수 함수가 지터 50%인 비콘에서 어떻게 동작하는지 예측하고, 탐지를 개선할 추가 특징(데이터 크기 일관성 등)을 설계하라.],
  [위 Sigma 규칙을 Suricata eve.json의 dns 이벤트에 맞게 logsource와 필드를 바꿔 다시 작성하라.],
  [SOAR 플레이북에서 자동 격리를 허용할 자산과 사람 승인이 필요한 자산을 구분하는 기준을 제시하라.],
  [conn.log에서 `history` 가 `Sr` 인 연결을 출발지별로 집계해 내부 스캔 호스트를 찾는 `zeek-cut` 파이프라인을 작성하고, 정상 스캐너(취약점 진단 서버)를 제외하는 방법을 제시하라.],
  [본문의 Sigma 규칙을 sigma-cli로 KQL·SPL·ES|QL로 변환하고, 처리 파이프라인을 바꿨을 때 필드 이름이 어떻게 달라지는지 비교하라.],
  [ECH가 전면 적용된 환경을 가정하고, 현재 SNI에 의존하는 탐지 세 가지를 다른 신호로 대체하는 설계를 제시하라.],
  [사례 흐름 표의 공격에서 '인지 시각'을 언제로 볼지 논의하고, 24시간 신고 기한 타이머를 포함한 SOAR 플레이북 단계를 YAML로 작성하라.],
  [자기 조직(또는 가상 조직)의 ATT&CK 커버리지를 데이터·규칙·검증 세 층으로 나눠 Navigator 레이어로 표현할 때, 가장 먼저 검증해야 할 기법 다섯 개와 그 이유를 쓰라.],
  [하루 경보 5,000건, 진양성 1%인 SOC의 개선 계획을 지표(MTTA, 진양성 비율) 목표와 함께 작성하라.],
)
