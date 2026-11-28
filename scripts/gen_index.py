#!/usr/bin/env python3
"""Regenerate Appendix E (chapters/appendix/e-index.typ) from the chapter sources.

usage: python3 scripts/gen_index.py [--dry]

For every term in TERMS, occurrences are counted per chapter (chapters/p*/chNN-*.typ).
- ASCII search keys are matched case-sensitively with ASCII word boundaries
  (a key is not matched when it is glued to another ASCII letter/digit), so short
  acronyms such as RIP, ATM, MED, SIP do not match inside longer words (RIPng, MEDIA,
  SIPRI ...). A Korean particle right after an acronym (e.g. "BGP는") still matches.
- Korean keys match as substrings; a space inside them is optional.
A chapter is listed when the term occurs there at least MIN_HITS times (terms that
never reach MIN_HITS fall back to single mentions); at most MAX_CHAPTERS chapters
(highest counts) are kept. The bold "main" chapter from the existing file is kept
when it is still listed; otherwise the chapter with the highest count is bold.
"""
import glob, os, re, sys, unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "chapters/appendix/e-index.typ")
MIN_HITS = 2
MAX_CHAPTERS = 10

# display term -> extra search keys (display term's own keys are derived automatically)
TERMS = """0-RTT|5G 코어|6G|802.1Q|ACL|ACME|AF_XDP|AI 데이터센터|ALOHA|Andromeda|ARP|ARPANET|AS 경로(AS_PATH)|ASN|ATM|AWS|Azure|B4|Batfish|BBR|BFD|BGP|BGP-LS|BGPsec|BMP|BUM 트래픽|CA(인증기관)|Calico|CDN|CGNAT|Cilium|Clos|CNI|conntrack|CoreDNS|CRC|CSAP(클라우드 보안인증)|CSMA/CD|CUBIC|CWDM/DWDM|DCQCN|DCTCP|DDoS|DHCP|DHCPv6|DiffServ/DSCP|Direct Connect|DNS|DNSSEC|DoH|DoT|DPDK|DPI|eBPF|ECH|ECMP|ECN|EIGRP|Envoy|epoll|Espresso|EVPN|ExpressRoute|Fat-tree|FIB|Flowspec|Gateway API|Geneve|gNB|gNMI|GPU|GRE|gRPC|Happy Eyeballs|HPACK/QPACK|HSTS|HTTP/1.1|HTTP/2|HTTP/3|Hubble|IANA|ICANN|ICMP|ICMPv6|IETF|IGMP|IKEv2|InfiniBand|Ingress|io_uring|IPFIX|IPsec|iptables|IPv4|IPv6|IPVS|IS-IS|Istio|IXP|JA3/JA4|Jupiter|KINX|KT|kube-proxy|Kubernetes|L4S|LACP|LDP|LEO 위성|LG유플러스|LLDP|LSA|LSP|MAC 주소|MACsec|Maglev|MCP|MEC|MED|MLAG|MPLS|MSS|mTLS|MTU|NAT|NAT64|NCCL|NDP|NETCONF|NetFlow|NetworkPolicy|nftables|NFV|NSFNET|NTP|NVLink|O-RAN|OAuth|OpenFlow|OpenTelemetry|OSI 7계층|OSPF|P4|PFC|PIM|PoP|PQC|Prometheus|PTP|QKD|QoS|QUIC|RADIUS|RAN|RDMA|RIB|RIP|RIR|RoCE|RPKI|RSVP-TE|RTP|RTT|Rust|SASE|SD-WAN|SDN|SDP|sFlow|SFP/QSFP|SIP|SK브로드밴드|SLAAC|SmartNIC/DPU|SNI|SNMP|SPIFFE|SR-MPLS|SRv6|SSE|Starlink|STP|Suricata|SYN 쿠키|TCP|TI-LFA|TLS|TLS 1.3|Tor|traceroute|Transit Gateway|TTL|UDP|Ultra Ethernet|UPF|URLLC|VLAN|VPC|VPN|VRF|VRRP|VXLAN|WebRTC|WebSocket|Wi-Fi 6/7|WireGuard|Wireshark|XDP|YANG|Zeek|가상화|가용성|경로 벡터|계층 모델|공개키|광섬유|국제 인터넷 거버넌스|금융망|금융보안원|기간망|네트워크 슬라이스|네트워크 슬라이싱|대역폭|대역폭-지연 곱(BDP)|데이터 주권|데이터 평면|데이터센터|도메인 네임|동적 라우팅|라우트 리크|라우트 리플렉터|라우팅 테이블|레이턴시(지연)|로드 밸런서|루트 서버|루프 방지|리졸버|링크 상태|마이크로세그멘테이션|망분리|멀티캐스트|멀티패스|메시지 큐/버퍼|모니터링|무선랜|반송파|방화벽|변조|보안 관제(SOC)|브로드캐스트|블랙홀|빔포밍|사이드카|서브넷|서비스 메시|서킷 스위칭|세그먼트 라우팅|소켓|수렴|스위치|스위칭 패브릭|스파인-리프|슬로 스타트|신호 대 잡음비|애니캐스트|양자 네트워크|에이전트|엣지 컴퓨팅|오버레이|오토노머스 네트워크|옵저버빌리티(관측성)|위성 통신|이더넷|인증서|인터넷 교환점|자율 시스템(AS)|재전송|전송 계층|전송망|전자금융감독규정|제로 트러스트|제어 평면|주소 고갈|지연 변동(지터)|체크섬|충돌 도메인|캡슐화|커널 우회|컨테이너|클라우드|타임아웃|터널|텔레메트리|통신사|트래픽 엔지니어링|트랜짓|패킷 교환|패킷 손실|패킷 캡처|퍼블릭 클라우드|프래그먼트(단편화)|프로토콜 스택|프롬프트 인젝션|피어링|하이퍼스케일러|해저 케이블|핸드셰이크|혼잡 윈도|혼잡 제어|홉|흐름 제어""".split("|")

# explicit search keys where automatic derivation would be wrong
KEYS = {
    "JA3/JA4": ["JA3", "JA4"],
    "DiffServ/DSCP": ["DiffServ", "DSCP"],
    "CWDM/DWDM": ["CWDM", "DWDM"],
    "HPACK/QPACK": ["HPACK", "QPACK"],
    "SFP/QSFP": ["SFP", "QSFP"],
    "SmartNIC/DPU": ["SmartNIC", "DPU"],
    "메시지 큐/버퍼": ["메시지 큐", "버퍼"],
    "Wi-Fi 6/7": ["Wi-Fi 6", "Wi-Fi 7", "Wi-Fi 6E"],
    "AS 경로(AS_PATH)": ["AS 경로", "AS_PATH", "AS\\_PATH"],
    "CA(인증기관)": ["인증기관", "인증 기관", "CA"],
    "CSAP(클라우드 보안인증)": ["CSAP", "클라우드 보안인증"],
    "대역폭-지연 곱(BDP)": ["대역폭-지연 곱", "BDP"],
    "레이턴시(지연)": ["레이턴시", "지연 시간"],
    "보안 관제(SOC)": ["보안 관제", "SOC"],
    "옵저버빌리티(관측성)": ["옵저버빌리티", "관측성"],
    "자율 시스템(AS)": ["자율 시스템"],
    "지연 변동(지터)": ["지연 변동", "지터"],
    "프래그먼트(단편화)": ["프래그먼트", "단편화"],
    "AF_XDP": ["AF_XDP", "AF\\_XDP"],
    "io_uring": ["io_uring", "io\\_uring"],
    "TLS": ["TLS"],
    "LEO 위성": ["LEO", "저궤도 위성"],
    "MAC 주소": ["MAC 주소"],
    "Tor": ["Tor"],
    "Fat-tree": ["Fat-tree", "fat-tree", "팻 트리"],
    "국제 인터넷 거버넌스": ["인터넷 거버넌스"],
    "금융망": ["금융망", "금융 전산망", "금융권 네트워크"],
    "기간망": ["기간망", "백본망"],
    "도메인 네임": ["도메인 네임", "도메인 이름"],
    "라우트 리크": ["라우트 리크", "경로 누출", "route leak"],
    "레이턴시(지연)": ["레이턴시", "지연 시간"],
    "멀티패스": ["멀티패스", "다중 경로", "MPTCP"],
    "서킷 스위칭": ["서킷 스위칭", "회선 교환"],
    "세그먼트 라우팅": ["세그먼트 라우팅", "Segment Routing"],
    "스위칭 패브릭": ["스위칭 패브릭", "패브릭"],
    "오토노머스 네트워크": ["오토노머스 네트워크", "자율 네트워크", "자율 운영 네트워크"],
}

ASCII = re.compile(r"[A-Za-z0-9]")


def keys_for(term):
    if term in KEYS:
        return KEYS[term]
    return [term]


def pattern(key):
    if re.fullmatch(r"[\x00-\x7f]+", key):
        # ASCII key: word boundary on ASCII alnum only (Korean particles may follow)
        return re.compile(r"(?<![A-Za-z0-9_])" + re.escape(key) + r"(?![A-Za-z0-9_])")
    parts = [re.escape(p) for p in key.split(" ")]
    return re.compile(r"\s?".join(parts))


def chapters():
    out = {}
    for p in sorted(glob.glob(os.path.join(ROOT, "chapters/p*/ch*.typ"))):
        m = re.match(r"ch(\d+)", os.path.basename(p))
        if not m:
            continue
        text = open(p, encoding="utf-8").read()
        # drop Typst line comments
        text = re.sub(r"(?m)^\s*//.*$", "", text)
        # drop fenced code/CLI listings: router names, variables etc. are not index mentions
        text = re.sub(r"```.*?```", "", text, flags=re.S)
        out.setdefault(int(m.group(1)), []).append(text)
    return {k: "\n".join(v) for k, v in out.items()}


CHO = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
CHO_GROUP = {"ㄲ": "ㄱ", "ㄸ": "ㄷ", "ㅃ": "ㅂ", "ㅆ": "ㅅ", "ㅉ": "ㅈ"}


def group(term):
    c = term[0]
    if c.isdigit():
        return "0–9"
    if c.isascii():
        return c.upper()
    code = ord(c) - 0xAC00
    if 0 <= code < 11172:
        g = CHO[code // 588]
        return CHO_GROUP.get(g, g)
    return "기타"


def sort_key(term):
    g = group(term)
    rank = 0 if g == "0–9" else 1 if g.isascii() else 2
    return (rank, term.lower())


def esc(s):
    return s.replace("_", "\\_").replace("~", "\\~")


def previous_bold():
    """bold chapter per term in the current e-index.typ (kept when still listed)."""
    out = {}
    if os.path.exists(OUT):
        for line in open(OUT, encoding="utf-8"):
            m = re.match(r"(.+?) #h\(1fr\) (.*)", line)
            if m:
                b = re.search(r"\*(\d+)\*", m.group(2))
                if b:
                    out[m.group(1).replace("\\_", "_")] = int(b.group(1))
    return out


def main():
    chs = chapters()
    prev = previous_bold()
    entries = []
    for term in TERMS:
        pats = [pattern(k) for k in keys_for(term)]
        counts = {}
        for n, text in chs.items():
            # count spans, not keys, so overlapping keys (Wi-Fi 6 / 6E) are not double counted
            spans = set()
            for p in pats:
                for m in p.finditer(text):
                    spans.add(m.start())
            if spans:
                counts[n] = len(spans)
        strong = {n: c for n, c in counts.items() if c >= MIN_HITS}
        # rarely-mentioned terms: fall back to single mentions rather than dropping them
        counts = strong or counts
        if not counts:
            print("no hits:", term, file=sys.stderr)
            continue
        top = sorted(counts, key=lambda n: (-counts[n], n))[:MAX_CHAPTERS]
        best = prev[term] if prev.get(term) in top else top[0]
        cells = ", ".join(f"*{n}*" if n == best else str(n) for n in sorted(top))
        entries.append((term, cells))
    entries.sort(key=lambda e: sort_key(e[0]))

    src = open(OUT, encoding="utf-8").read()
    head = src[: src.index("#columns(")]
    lines = ["#columns(2, gutter: 7mm)["]
    cur = None
    for term, cells in entries:
        g = group(term)
        if g != cur:
            lines.append(f"#group-head[{g}]")
            cur = g
        lines.append(f"{esc(term)} #h(1fr) {cells}\n")
    lines.append("]\n")
    body = head + "\n".join(lines)
    if "--dry" in sys.argv:
        print(body)
    else:
        open(OUT, "w", encoding="utf-8").write(body)
        print(f"wrote {OUT}: {len(entries)} entries", file=sys.stderr)


if __name__ == "__main__":
    main()
