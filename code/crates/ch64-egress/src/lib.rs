//! 에이전트 egress 허용 목록 정책 매처 (기본 거부).
//! 규칙 문법: `host:port` / `*.suffix:port` / `host:*`

#[derive(Debug, Clone, PartialEq)]
pub enum HostPat { Exact(String), Suffix(String) }

#[derive(Debug, Clone, PartialEq)]
pub struct Rule { pub host: HostPat, pub port: Option<u16> }

#[derive(Debug, PartialEq)]
pub enum Decision { Allow(usize), Deny }

fn norm(h: &str) -> String { h.trim_end_matches('.').to_ascii_lowercase() }

impl Rule {
    pub fn parse(s: &str) -> Result<Rule, String> {
        let (h, p) = s.rsplit_once(':').ok_or("포트 누락")?;
        let port = if p == "*" { None } else { Some(p.parse::<u16>().map_err(|_| "잘못된 포트")?) };
        let h = norm(h);
        if h.is_empty() || h == "*" { return Err("전체 와일드카드 금지".into()); }
        let host = if let Some(rest) = h.strip_prefix("*.") {
            if rest.contains('*') || !rest.contains('.') { return Err("과도한 와일드카드".into()); }
            HostPat::Suffix(rest.to_string())
        } else if h.contains('*') {
            return Err("중간 와일드카드 금지".into());
        } else { HostPat::Exact(h) };
        Ok(Rule { host, port })
    }

    pub fn matches(&self, host: &str, port: u16) -> bool {
        let h = norm(host);
        let host_ok = match &self.host {
            HostPat::Exact(e) => &h == e,
            // *.example.com 은 a.example.com 에 매칭, example.com 자체와 evilexample.com 에는 불일치
            HostPat::Suffix(s) => h.len() > s.len() + 1 && h.ends_with(s.as_str())
                && h.as_bytes()[h.len() - s.len() - 1] == b'.',
        };
        host_ok && self.port.map_or(true, |p| p == port)
    }
}

pub struct Policy { rules: Vec<Rule> }

impl Policy {
    pub fn parse(text: &str) -> Result<Policy, String> {
        let rules = text.lines().map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .map(Rule::parse).collect::<Result<_, _>>()?;
        Ok(Policy { rules })
    }
    /// IP 리터럴은 기본 거부(DNS 우회·메타데이터 엔드포인트 차단).
    pub fn decide(&self, host: &str, port: u16) -> Decision {
        if host.parse::<std::net::IpAddr>().is_ok() || host.starts_with('[') { return Decision::Deny; }
        self.rules.iter().position(|r| r.matches(host, port)).map_or(Decision::Deny, Decision::Allow)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn p() -> Policy { Policy::parse("# 정책\napi.github.com:443\n*.pypi.org:443\ninternal.corp:*\n").unwrap() }

    #[test] fn exact() { assert_eq!(p().decide("API.GitHub.com.", 443), Decision::Allow(0)); }
    #[test] fn wrong_port() { assert_eq!(p().decide("api.github.com", 80), Decision::Deny); }
    #[test] fn suffix() {
        assert_eq!(p().decide("files.pypi.org", 443), Decision::Allow(1));
        assert_eq!(p().decide("pypi.org", 443), Decision::Deny);
        assert_eq!(p().decide("evilpypi.org", 443), Decision::Deny);
    }
    #[test] fn any_port() { assert_eq!(p().decide("internal.corp", 8080), Decision::Allow(2)); }
    #[test] fn ip_literal_denied() {
        assert_eq!(p().decide("169.254.169.254", 80), Decision::Deny);
        assert_eq!(p().decide("[::1]", 443), Decision::Deny);
    }
    #[test] fn default_deny() { assert_eq!(p().decide("paste.example", 443), Decision::Deny); }
    #[test] fn reject_bad_rules() {
        assert!(Rule::parse("*:443").is_err());
        assert!(Rule::parse("*.com:443").is_err());
        assert!(Rule::parse("a.*.com:443").is_err());
        assert!(Rule::parse("host").is_err());
    }
}
