import Foundation
import SingBoxCore

// MARK: - 字段描述

struct FieldSpec: Identifiable {
    enum Kind {
        case text
        case number
        case toggle
        case picker
        case list
        case textarea
        /// 多行长文本（私钥这类带换行的单值，存成一个字符串而不是列表）
        case longText
        /// tag 定义处：文本输入（改名会同步所有引用）
        case tag
        /// tag 引用处：从已有 tag 里单选
        case tagPicker
        /// tag 引用处：从已有 tag 里多选
        case tagList
        /// 固定枚举的多选（protocol / network / query_type 等）
        case choiceList
    }

    var key: String
    var label: String
    var kind: Kind
    var options: [String] = []
    var placeholder: String = ""
    var help: String? = nil
    /// 该字段涉及的 tag 类型（.tag / .tagPicker / .tagList 必填）
    var ref: TagRef? = nil
    /// route rule 的 action：切换时清掉不适用的动作字段
    var prunesActionFields: Bool = false
    /// transport.type：切换时清掉该传输层不适用的字段
    var prunesTransportFields: Bool = false

    var id: String { key + "|" + label }
}

struct FieldSection: Identifiable {
    var title: String?
    var icon: String?
    var fields: [FieldSpec]
    var id: String { (title ?? "") + "|" + fields.map(\.id).joined() }
}

// MARK: - 各类型配置字段

enum Schema {
    static let vlessFlowOptions = ["xtls-rprx-vision"]
    static let fingerprintOptions = ["chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized"]
    static let outboundTypes = ["vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic",
                                "anytls", "ssh", "socks", "http", "wireguard", "direct", "block", "selector", "urltest"]
    static let inboundTypes = ["tun", "socks", "mixed", "http", "redirect", "tproxy"]
    /// route.rules[].protocol 的常见取值
    static let protocolOptions = ["http", "tls", "quic", "stun", "dns", "bittorrent", "dtls", "ssh"]
    static let networkOptions = ["tcp", "udp"]
    /// dns.rules[].query_type 的常见取值
    static let queryTypeOptions = ["A", "AAAA", "CNAME", "NS", "TXT", "MX", "SRV", "PTR", "HTTPS", "SVCB", "ANY"]
    static let clashModeOptions = ["Rule", "Global", "Direct"]
    static let endpointTypes = ["wireguard", "tailscale"]

    static func baseSection(ref: TagRef, showType: Bool = true, types: [String] = []) -> FieldSection {
        var fields: [FieldSpec] = []
        if showType {
            fields.append(FieldSpec(key: "type", label: "类型", kind: .picker, options: types))
        }
        fields.append(FieldSpec(key: "tag", label: "标签 tag", kind: .tag, placeholder: "唯一名称", ref: ref))
        return FieldSection(title: "基本", icon: "tag", fields: fields)
    }

    static var tlsSection: FieldSection {
        FieldSection(title: "TLS", icon: "lock.shield", fields: [
            FieldSpec(key: "tls.enabled", label: "启用 TLS", kind: .toggle),
            FieldSpec(key: "tls.server_name", label: "SNI", kind: .text, placeholder: "www.example.com"),
            FieldSpec(key: "tls.insecure", label: "跳过证书校验", kind: .toggle),
            FieldSpec(key: "tls.alpn", label: "ALPN", kind: .list, placeholder: "h2\nhttp/1.1"),
            FieldSpec(key: "tls.min_version", label: "最低版本", kind: .picker, options: ["1.0", "1.1", "1.2", "1.3"]),
            FieldSpec(key: "tls.utls.enabled", label: "uTLS", kind: .toggle),
            FieldSpec(key: "tls.utls.fingerprint", label: "uTLS 指纹", kind: .picker, options: fingerprintOptions),
            FieldSpec(key: "tls.reality.enabled", label: "Reality", kind: .toggle),
            FieldSpec(key: "tls.reality.public_key", label: "Reality 公钥", kind: .text, placeholder: "public_key"),
            FieldSpec(key: "tls.reality.short_id", label: "Reality short_id", kind: .text),
            FieldSpec(key: "tls.ech.enabled", label: "ECH", kind: .toggle),
        ])
    }

    static var transportSection: FieldSection {
        FieldSection(title: "传输层 transport", icon: "arrow.left.arrow.right", fields: [
            FieldSpec(key: "transport.type", label: "类型", kind: .picker,
                      options: ["http", "ws", "grpc", "httpupgrade", "quic"], prunesTransportFields: true),
            FieldSpec(key: "transport.host", label: "Host", kind: .text),
            FieldSpec(key: "transport.path", label: "Path", kind: .text, placeholder: "/path"),
            FieldSpec(key: "transport.service_name", label: "gRPC service", kind: .text),
            FieldSpec(key: "transport.headers", label: "Headers (JSON)", kind: .textarea, placeholder: "{\"Host\":\"example.com\"}"),
            FieldSpec(key: "transport.max_early_data", label: "max_early_data", kind: .number),
            FieldSpec(key: "transport.early_data_header_name", label: "early_data_header", kind: .text),
        ])
    }

    static var multiplexSection: FieldSection {
        FieldSection(title: "多路复用 multiplex", icon: "square.stack.3d.up", fields: [
            FieldSpec(key: "multiplex.enabled", label: "启用", kind: .toggle),
            FieldSpec(key: "multiplex.protocol", label: "协议", kind: .picker, options: ["smux", "yamux", "h2mux"]),
            FieldSpec(key: "multiplex.max_streams", label: "max_streams", kind: .number),
            FieldSpec(key: "multiplex.padding", label: "padding", kind: .toggle),
        ])
    }

    // MARK: ssh

    /// SSH 出站：密码 / 私钥（内容或路径）认证，host_key 固定，1.14 起可选 cipher / mac / kex_algorithm
    static var sshAuthFields: [FieldSpec] {
        [
            FieldSpec(key: "server", label: "服务器", kind: .text, placeholder: "IP 或域名"),
            FieldSpec(key: "server_port", label: "端口", kind: .number, placeholder: "22"),
            FieldSpec(key: "user", label: "用户名", kind: .text, placeholder: "root"),
            FieldSpec(key: "password", label: "密码", kind: .text, help: "密码认证；和私钥认证可同时填"),
            FieldSpec(key: "private_key", label: "私钥内容", kind: .longText,
                      placeholder: "-----BEGIN OPENSSH PRIVATE KEY-----"),
            FieldSpec(key: "private_key_path", label: "私钥路径", kind: .text, placeholder: "$HOME/.ssh/id_rsa"),
            FieldSpec(key: "private_key_passphrase", label: "私钥口令", kind: .text),
        ]
    }

    static var sshOptionFields: [FieldSpec] {
        [
            FieldSpec(key: "host_key", label: "host_key", kind: .list,
                      placeholder: "ecdsa-sha2-nistp256 AAAA...（留空 = 接受任意主机密钥）"),
            FieldSpec(key: "host_key_algorithms", label: "host_key_algorithms", kind: .list, placeholder: "ssh-ed25519"),
            FieldSpec(key: "client_version", label: "client_version", kind: .text, placeholder: "SSH-2.0-OpenSSH_7.4p1"),
            FieldSpec(key: "cipher", label: "cipher（≥1.14）", kind: .list, placeholder: "aes128-ctr"),
            FieldSpec(key: "mac", label: "mac（≥1.14）", kind: .list, placeholder: "hmac-sha2-256"),
            FieldSpec(key: "kex_algorithm", label: "kex_algorithm（≥1.14）", kind: .list, placeholder: "curve25519-sha256"),
        ]
    }

    static var sshDialFields: [FieldSpec] {
        [
            FieldSpec(key: "detour", label: "detour", kind: .tagPicker, help: "先走这个出站再连 SSH", ref: .outbound),
            FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            FieldSpec(key: "connect_timeout", label: "连接超时", kind: .text, placeholder: "5s"),
            FieldSpec(key: "tcp_fast_open", label: "TCP Fast Open", kind: .toggle),
        ]
    }

    // MARK: outbounds

    static func outboundSections(type: String) -> [FieldSection] {
        let base = baseSection(ref: .outbound, showType: false, types: outboundTypes)
        if type == "ssh" {
            // SSH 只支持 TCP，没有 TLS / 传输层 / 多路复用，单独排一套表单
            return [
                base,
                FieldSection(title: "服务器 / 认证", icon: "server.rack", fields: sshAuthFields),
                FieldSection(title: "SSH 选项", icon: "terminal", fields: sshOptionFields),
                FieldSection(title: "拨号 dial", icon: "arrow.triangle.branch", fields: sshDialFields),
            ]
        }
        var sections: [FieldSection] = [base]
        var specific: [FieldSpec] = []

        switch type {
        case "vless":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text, placeholder: "IP 或域名"),
                FieldSpec(key: "server_port", label: "端口", kind: .number, placeholder: "443"),
                FieldSpec(key: "uuid", label: "UUID", kind: .text),
                FieldSpec(key: "flow", label: "flow", kind: .picker, options: vlessFlowOptions),
                FieldSpec(key: "network", label: "network", kind: .picker, options: ["tcp", "udp"]),
                FieldSpec(key: "packet_encoding", label: "packet_encoding", kind: .picker, options: ["xudp"]),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "vmess":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "uuid", label: "UUID", kind: .text),
                FieldSpec(key: "security", label: "加密", kind: .picker,
                          options: ["auto", "aes-128-gcm", "chacha20-poly1305", "none", "zero"]),
                FieldSpec(key: "alter_id", label: "alter_id", kind: .number),
                FieldSpec(key: "global_padding", label: "global_padding", kind: .toggle),
                FieldSpec(key: "authenticated_length", label: "authenticated_length", kind: .toggle),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "trojan":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "shadowsocks":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "method", label: "加密方法", kind: .picker, options: [
                    "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305",
                    "aes-128-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305", "none",
                ]),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "plugin", label: "插件", kind: .text),
                FieldSpec(key: "plugin_opts", label: "插件参数", kind: .text),
                FieldSpec(key: "udp_over_tcp", label: "UDP over TCP", kind: .toggle),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "hysteria2":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "up_mbps", label: "上行 Mbps", kind: .number),
                FieldSpec(key: "down_mbps", label: "下行 Mbps", kind: .number),
                FieldSpec(key: "obfs.type", label: "混淆类型", kind: .picker, options: ["salamander"]),
                FieldSpec(key: "obfs.password", label: "混淆密码", kind: .text),
                FieldSpec(key: "network", label: "network", kind: .picker, options: ["tcp", "udp"]),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "tuic":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "uuid", label: "UUID", kind: .text),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "congestion_control", label: "拥塞控制", kind: .picker, options: ["cubic", "new_reno", "bbr"]),
                FieldSpec(key: "udp_relay_mode", label: "UDP relay", kind: .picker, options: ["native", "quic"]),
                FieldSpec(key: "udp_over_stream", label: "udp_over_stream", kind: .toggle),
                FieldSpec(key: "zero_rtt_handshake", label: "0-RTT", kind: .toggle),
                FieldSpec(key: "heartbeat", label: "heartbeat", kind: .text),
            ]
        case "anytls":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "idle_session_check_interval", label: "会话检查间隔", kind: .text),
                FieldSpec(key: "idle_session_timeout", label: "会话超时", kind: .text),
                FieldSpec(key: "min_idle_session", label: "最少空闲会话", kind: .number),
            ]
        case "socks", "http":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "username", label: "用户名", kind: .text),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "version", label: "版本", kind: .picker, options: ["4", "4a", "5"]),
                FieldSpec(key: "network", label: "network", kind: .picker, options: ["tcp", "udp"]),
                FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .tagPicker, ref: .dnsServer),
            ]
        case "wireguard":
            specific = [
                FieldSpec(key: "server", label: "服务器", kind: .text),
                FieldSpec(key: "server_port", label: "端口", kind: .number),
                FieldSpec(key: "local_address", label: "本地地址", kind: .list, placeholder: "10.0.0.2/32"),
                FieldSpec(key: "private_key", label: "私钥", kind: .text),
                FieldSpec(key: "peer_public_key", label: "对端公钥", kind: .text),
                FieldSpec(key: "pre_shared_key", label: "预共享密钥", kind: .text),
                FieldSpec(key: "reserved", label: "reserved", kind: .list, placeholder: "1\n2\n3"),
                FieldSpec(key: "mtu", label: "MTU", kind: .number),
            ]
        case "direct":
            specific = [
                FieldSpec(key: "override_address", label: "覆盖地址", kind: .text),
                FieldSpec(key: "override_port", label: "覆盖端口", kind: .number),
            ]
        case "selector", "urltest":
            specific = [
                FieldSpec(key: "outbounds", label: "候选出站", kind: .tagList, ref: .outbound),
                FieldSpec(key: "default", label: "默认出站", kind: .tagPicker, ref: .outbound),
                FieldSpec(key: "interrupt_exist_connections", label: "中断已有连接", kind: .toggle),
            ]
            if type == "urltest" {
                specific.append(contentsOf: [
                    FieldSpec(key: "url", label: "测速 URL", kind: .text, placeholder: "https://www.gstatic.com/generate_204"),
                    FieldSpec(key: "interval", label: "测速间隔", kind: .text, placeholder: "3m"),
                    FieldSpec(key: "tolerance", label: "容差 (ms)", kind: .number),
                    FieldSpec(key: "idle_timeout", label: "空闲超时", kind: .text),
                ])
            }
        default:
            break
        }

        sections.append(FieldSection(title: "服务器", icon: "server.rack", fields: specific))

        if ["vless", "vmess", "trojan", "hysteria2", "tuic", "anytls"].contains(type) {
            sections.append(tlsSection)
        }
        if ["vless", "vmess", "trojan"].contains(type) {
            sections.append(transportSection)
            sections.append(multiplexSection)
        }
        return sections
    }

    // MARK: inbounds

    static func inboundSections(type: String) -> [FieldSection] {
        var sections: [FieldSection] = [baseSection(ref: .inbound, showType: false, types: inboundTypes)]
        var specific: [FieldSpec] = []

        switch type {
        case "tun":
            specific = [
                FieldSpec(key: "interface_name", label: "网卡名", kind: .text, placeholder: "utun888"),
                FieldSpec(key: "address", label: "地址", kind: .list, placeholder: "172.30.0.1/30\nfdfe:dcba:9876::1/126"),
                FieldSpec(key: "mtu", label: "MTU", kind: .number),
                FieldSpec(key: "auto_route", label: "自动路由", kind: .toggle),
                FieldSpec(key: "strict_route", label: "严格路由", kind: .toggle),
                FieldSpec(key: "auto_redirect", label: "auto_redirect", kind: .toggle),
                FieldSpec(key: "stack", label: "协议栈", kind: .picker, options: ["system", "gvisor", "mixed"]),
                FieldSpec(key: "endpoint_independent_nat", label: "独立 NAT", kind: .toggle),
                FieldSpec(key: "udp_timeout", label: "UDP 超时", kind: .text, placeholder: "5m"),
                FieldSpec(key: "route_exclude_address", label: "路由排除地址", kind: .list),
                FieldSpec(key: "route_address", label: "强制路由地址", kind: .list),
                FieldSpec(key: "include_uid", label: "include_uid", kind: .list),
                FieldSpec(key: "exclude_uid", label: "exclude_uid", kind: .list),
            ]
        case "socks", "mixed", "http", "redirect", "tproxy":
            specific = [
                FieldSpec(key: "listen", label: "监听地址", kind: .text, placeholder: "127.0.0.1"),
                FieldSpec(key: "listen_port", label: "监听端口", kind: .number, placeholder: "1080"),
                FieldSpec(key: "username", label: "用户名", kind: .text),
                FieldSpec(key: "password", label: "密码", kind: .text),
                FieldSpec(key: "udp_timeout", label: "UDP 超时", kind: .text),
                FieldSpec(key: "network", label: "network", kind: .picker, options: ["tcp", "udp"]),
            ]
        default:
            break
        }
        sections.append(FieldSection(title: "监听", icon: "dot.radiowaves.left.and.right", fields: specific))
        return sections
    }

    // MARK: endpoints

    static func endpointSections(type: String) -> [FieldSection] {
        var sections: [FieldSection] = [baseSection(ref: .outbound, showType: false, types: endpointTypes)]
        if type == "wireguard" {
            sections.append(FieldSection(title: "WireGuard", icon: "point.3.filled.connected.trianglepath.dotted", fields: [
                FieldSpec(key: "system", label: "使用系统接口", kind: .toggle),
                FieldSpec(key: "mtu", label: "MTU", kind: .number),
                FieldSpec(key: "address", label: "本地地址", kind: .list, placeholder: "10.0.0.2/32"),
                FieldSpec(key: "private_key", label: "私钥", kind: .text),
                FieldSpec(key: "udp_timeout", label: "UDP 超时", kind: .text),
                FieldSpec(key: "detour", label: "detour", kind: .tagPicker, ref: .outbound),
            ]))
        } else {
            sections.append(FieldSection(title: "Tailscale", icon: "network", fields: [
                FieldSpec(key: "hostname", label: "主机名", kind: .text),
                FieldSpec(key: "state_directory", label: "状态目录", kind: .text),
                FieldSpec(key: "auth_key", label: "Auth Key", kind: .text),
                FieldSpec(key: "control_url", label: "Control URL", kind: .text),
                FieldSpec(key: "ephemeral", label: "临时节点", kind: .toggle),
                FieldSpec(key: "accept_routes", label: "接受路由", kind: .toggle),
                FieldSpec(key: "advertise_routes", label: "宣告路由", kind: .list),
                FieldSpec(key: "advertise_exit_node", label: "出口节点", kind: .toggle),
            ]))
        }
        return sections
    }

    /// 一个类型支持哪些顶层字段（用于切换类型时保留两边都有的字段）
    static func topLevelKeys(_ sections: [FieldSection]) -> Set<String> {
        var keys = Set<String>()
        for section in sections {
            for field in section.fields {
                keys.insert(field.key.split(separator: ".").first.map(String.init) ?? field.key)
            }
        }
        return keys
    }

    static func outboundKeys(_ type: String) -> Set<String> { topLevelKeys(outboundSections(type: type)) }
    static func inboundKeys(_ type: String) -> Set<String> { topLevelKeys(inboundSections(type: type)) }
    static func endpointKeys(_ type: String) -> Set<String> { topLevelKeys(endpointSections(type: type)) }
    static func ruleSetKeys(_ type: String) -> Set<String> { topLevelKeys(ruleSetSections(type: type)) }
    static func dnsServerKeys(_ type: String) -> Set<String> { topLevelKeys(dnsServerSections(type: type)) }

    static let wireGuardPeerFields: [FieldSpec] = [
        FieldSpec(key: "address", label: "对端地址", kind: .text),
        FieldSpec(key: "port", label: "端口", kind: .number),
        FieldSpec(key: "public_key", label: "公钥", kind: .text),
        FieldSpec(key: "pre_shared_key", label: "预共享密钥", kind: .text),
        FieldSpec(key: "reserved", label: "reserved", kind: .list),
        FieldSpec(key: "allowed_ips", label: "allowed_ips", kind: .list),
        FieldSpec(key: "persistent_keepalive_interval", label: "keepalive (秒)", kind: .number),
    ]

    // MARK: route.rules

    static let routeRuleActionOptions = ["route", "reject", "hijack-dns", "sniff", "resolve"]

    /// 每种动作专属的字段：切换动作时清掉不适用的，避免写出 sing-box 不接受的组合
    static let actionFields: [String: [String]] = [
        "route": ["outbound", "override_address", "override_port"],
        "reject": ["method", "no_drop"],
        "hijack-dns": [],
        "sniff": [],
        "resolve": ["server", "disable_cache", "rewrite_ttl", "client_subnet"],
    ]

    /// 传输层各自的字段：切换 transport.type 时清掉不适用的（否则 sing-box 会报错）
    static let transportFields: [String: [String]] = [
        "http": ["host", "path", "headers", "max_early_data", "early_data_header_name"],
        "ws": ["path", "headers", "max_early_data", "early_data_header_name"],
        "grpc": ["service_name"],
        "httpupgrade": ["host", "path", "headers"],
        "quic": [],
    ]

    static func fieldsForTransport(_ type: String) -> [String] {
        transportFields[type] ?? []
    }

    static var transportKnownKeys: Set<String> {
        Set(transportFields.values.flatMap { $0 })
    }

    /// dns.rules[].action 的专属字段
    static let dnsActionFields: [String: [String]] = [
        "route": ["server"],
        "reject": [],
        "predefined": [],
    ]

    static func dnsFieldsForAction(_ action: String) -> [String] {
        dnsActionFields[action.isEmpty ? "route" : action] ?? ["server"]
    }

    static let dnsActionExclusiveKeys: Set<String> = ["server"]

    static func fieldsForAction(_ action: String) -> [String] {
        actionFields[action.isEmpty ? "route" : action] ?? []
    }

    static var actionExclusiveKeys: Set<String> {
        Set(actionFields.values.flatMap { $0 })
    }

    /// 出站选的是 wireguard / tailscale 端点时才显示 preferred_by
    /// （sing-box ≥ 1.13：要求这些端点的优选路由命中才算匹配，值是端点 tag）
    static func preferredByFields(rule: JSONValue, outboundIsEndpoint: Bool) -> [FieldSpec] {
        guard outboundIsEndpoint || !rule["preferred_by"].isNull else { return [] }
        return [
            FieldSpec(key: "preferred_by", label: "preferred_by", kind: .tagList,
                      help: "端点优选路由，填端点 tag（≥1.13）", ref: .endpoint),
        ]
    }

    /// action 决定显示哪些动作字段；已经填了值的字段即使不适用也会保留（方便清理）
    static func routeRuleSections(action: String, rule: JSONValue, outboundIsEndpoint: Bool = false) -> [FieldSection] {
        let act = action.isEmpty ? "route" : action
        let allowed = Set(fieldsForAction(act))
        func keep(_ spec: FieldSpec) -> Bool {
            allowed.contains(spec.key) || !rule[spec.key].isNull
        }

        var actionSpecs: [FieldSpec] = [
            FieldSpec(key: "action", label: "动作", kind: .picker,
                      options: routeRuleActionOptions, prunesActionFields: true),
        ]
        let optionalSpecs: [FieldSpec] = [
            FieldSpec(key: "outbound", label: "出站 tag", kind: .tagPicker, ref: .outbound),
            FieldSpec(key: "server", label: "DNS 服务器", kind: .tagPicker, ref: .dnsServer),
            FieldSpec(key: "method", label: "reject 方式", kind: .picker, options: ["default", "drop", "reply"]),
            FieldSpec(key: "no_drop", label: "no_drop", kind: .toggle),
            FieldSpec(key: "override_address", label: "覆盖地址", kind: .text),
            FieldSpec(key: "override_port", label: "覆盖端口", kind: .number),
            FieldSpec(key: "rewrite_ttl", label: "改写 TTL", kind: .number),
            FieldSpec(key: "disable_cache", label: "禁用缓存", kind: .toggle),
        ]
        actionSpecs.append(contentsOf: optionalSpecs.filter(keep))

        return [
            FieldSection(title: "匹配条件", icon: "line.3.horizontal.decrease", fields: [
                FieldSpec(key: "inbound", label: "入站 tag", kind: .tagList, ref: .inbound),
                FieldSpec(key: "protocol", label: "协议", kind: .choiceList, options: protocolOptions),
                FieldSpec(key: "domain", label: "域名", kind: .list, placeholder: "example.com"),
                FieldSpec(key: "domain_suffix", label: "域名后缀", kind: .list, placeholder: ".example.com"),
                FieldSpec(key: "domain_keyword", label: "域名关键字", kind: .list),
                FieldSpec(key: "domain_regex", label: "域名正则", kind: .list),
                FieldSpec(key: "ip_cidr", label: "IP CIDR", kind: .list, placeholder: "10.0.0.0/8"),
                FieldSpec(key: "ip_is_private", label: "私有 IP", kind: .toggle),
                FieldSpec(key: "port", label: "端口", kind: .list, placeholder: "443"),
                FieldSpec(key: "port_range", label: "端口范围", kind: .list, placeholder: "1000:2000"),
                FieldSpec(key: "source_ip_cidr", label: "来源 IP", kind: .list),
                FieldSpec(key: "source_port", label: "来源端口", kind: .list),
                FieldSpec(key: "network", label: "网络", kind: .choiceList, options: networkOptions),
                FieldSpec(key: "clash_mode", label: "Clash 模式", kind: .picker, options: clashModeOptions),
                FieldSpec(key: "rule_set", label: "规则集", kind: .tagList, ref: .ruleSet),
                FieldSpec(key: "invert", label: "反向匹配", kind: .toggle),
            ] + preferredByFields(rule: rule, outboundIsEndpoint: outboundIsEndpoint)),
            FieldSection(title: "动作 / 出口", icon: "arrow.turn.down.right", fields: actionSpecs),
        ]
    }

    // MARK: rule_set

    static func ruleSetSections(type: String) -> [FieldSection] {
        var fields: [FieldSpec] = [
            FieldSpec(key: "type", label: "类型", kind: .picker, options: ["local", "remote", "inline"]),
            FieldSpec(key: "tag", label: "标签 tag", kind: .tag, placeholder: "geosite-cn", ref: .ruleSet),
        ]
        switch type {
        case "local":
            fields.append(FieldSpec(key: "format", label: "格式", kind: .picker, options: ["binary", "source"]))
            fields.append(FieldSpec(key: "path", label: "文件路径", kind: .text, placeholder: "/path/to/geosite-cn.srs"))
        case "remote":
            fields.append(FieldSpec(key: "format", label: "格式", kind: .picker, options: ["binary", "source"]))
            fields.append(FieldSpec(key: "url", label: "下载地址", kind: .text))
            fields.append(FieldSpec(key: "update_interval", label: "更新间隔", kind: .text, placeholder: "1d"))
            fields.append(FieldSpec(key: "download_detour", label: "下载出站", kind: .tagPicker, ref: .outbound))
        default:
            break
        }
        return [FieldSection(title: "规则集", icon: "square.stack.3d.down.right", fields: fields)]
    }

    static let inlineRuleFields: [FieldSpec] = [
        FieldSpec(key: "domain", label: "域名", kind: .list),
        FieldSpec(key: "domain_suffix", label: "域名后缀", kind: .list),
        FieldSpec(key: "domain_keyword", label: "域名关键字", kind: .list),
        FieldSpec(key: "domain_regex", label: "域名正则", kind: .list),
        FieldSpec(key: "ip_cidr", label: "IP CIDR", kind: .list),
        FieldSpec(key: "port", label: "端口", kind: .list),
        FieldSpec(key: "port_range", label: "端口范围", kind: .list),
        FieldSpec(key: "source_ip_cidr", label: "来源 IP", kind: .list),
        FieldSpec(key: "process_name", label: "进程名", kind: .list),
    ]

    // MARK: dns

    static func dnsServerSections(type: String) -> [FieldSection] {
        var fields: [FieldSpec] = [
            FieldSpec(key: "tag", label: "标签 tag", kind: .tag, placeholder: "dns-https", ref: .dnsServer),
        ]
        switch type {
        case "local":
            break
        case "hosts":
            fields.append(FieldSpec(key: "predefined", label: "预定义记录 (JSON)", kind: .textarea,
                                    placeholder: "{\"example.com\":\"1.2.3.4\"}"))
        case "fakeip":
            fields.append(FieldSpec(key: "inet4_range", label: "IPv4 范围", kind: .text, placeholder: "198.18.0.0/15"))
            fields.append(FieldSpec(key: "inet6_range", label: "IPv6 范围", kind: .text))
        default:
            fields.append(FieldSpec(key: "server", label: "服务器地址", kind: .text, placeholder: "8.8.8.8"))
            fields.append(FieldSpec(key: "server_port", label: "端口", kind: .number))
            fields.append(FieldSpec(key: "path", label: "DoH 路径", kind: .text, placeholder: "/dns-query"))
            fields.append(FieldSpec(key: "detour", label: "出站 / detour", kind: .tagPicker, ref: .outbound))
            fields.append(FieldSpec(key: "domain_resolver", label: "域名解析器", kind: .text))
            fields.append(FieldSpec(key: "insecure", label: "跳过证书校验", kind: .toggle))
        }
        return [FieldSection(title: "DNS 服务器", icon: "network", fields: fields)]
    }

    static var dnsRuleSections: [FieldSection] {
        [
            FieldSection(title: "DNS 规则", icon: "arrow.triangle.branch", fields: [
                FieldSpec(key: "action", label: "动作", kind: .picker, options: ["route", "reject", "predefined"]),
                FieldSpec(key: "server", label: "DNS 服务器", kind: .tagPicker, ref: .dnsServer),
                FieldSpec(key: "rule_set", label: "规则集", kind: .tagList, ref: .ruleSet),
                FieldSpec(key: "domain", label: "域名", kind: .list),
                FieldSpec(key: "domain_suffix", label: "域名后缀", kind: .list),
                FieldSpec(key: "domain_keyword", label: "域名关键字", kind: .list),
                FieldSpec(key: "query_type", label: "查询类型", kind: .choiceList, options: queryTypeOptions),
                FieldSpec(key: "inbound", label: "入站 tag", kind: .tagList, ref: .inbound),
                FieldSpec(key: "clash_mode", label: "Clash 模式", kind: .picker, options: clashModeOptions),
                FieldSpec(key: "disable_cache", label: "禁用缓存", kind: .toggle),
                FieldSpec(key: "rewrite_ttl", label: "改写 TTL", kind: .number),
                FieldSpec(key: "client_subnet", label: "client_subnet", kind: .text),
            ]),
        ]
    }

    // MARK: 通用

    static var generalSections: [FieldSection] {
        [
            FieldSection(title: "日志", icon: "doc.text", fields: [
                FieldSpec(key: "log.level", label: "级别", kind: .picker, options: ["trace", "debug", "info", "warn", "error", "fatal"]),
                FieldSpec(key: "log.timestamp", label: "时间戳", kind: .toggle),
                FieldSpec(key: "log.output", label: "输出文件", kind: .text),
            ]),
            FieldSection(title: "路由", icon: "arrow.triangle.swap", fields: [
                FieldSpec(key: "route.final", label: "默认出站 final", kind: .tagPicker, ref: .outbound),
                FieldSpec(key: "route.auto_detect_interface", label: "自动检测网卡", kind: .toggle),
                FieldSpec(key: "route.default_domain_resolver.server", label: "默认域名解析器", kind: .tagPicker, ref: .dnsServer),
                FieldSpec(key: "route.find_process", label: "find_process", kind: .toggle),
            ]),
            FieldSection(title: "DNS 全局", icon: "globe", fields: [
                FieldSpec(key: "dns.final", label: "默认 DNS final", kind: .tagPicker, ref: .dnsServer),
                FieldSpec(key: "dns.strategy", label: "解析策略", kind: .picker,
                          options: ["prefer_ipv4", "prefer_ipv6", "ipv4_only", "ipv6_only"]),
                FieldSpec(key: "dns.disable_cache", label: "禁用缓存", kind: .toggle),
                FieldSpec(key: "dns.independent_cache", label: "独立缓存", kind: .toggle),
                FieldSpec(key: "dns.reverse_mapping", label: "反向映射", kind: .toggle),
            ]),
            FieldSection(title: "统计 / 缓存", icon: "chart.bar", fields: [
                FieldSpec(key: "experimental.clash_api.external_controller", label: "Clash API 地址", kind: .text, placeholder: "127.0.0.1:9090"),
                FieldSpec(key: "experimental.clash_api.secret", label: "Clash API 密钥", kind: .text),
                FieldSpec(key: "experimental.cache_file.enabled", label: "启用缓存文件", kind: .toggle),
                FieldSpec(key: "experimental.cache_file.path", label: "缓存文件路径", kind: .text, placeholder: "cache.db"),
                FieldSpec(key: "experimental.cache_file.store_fakeip", label: "存储 fakeip", kind: .toggle),
                FieldSpec(key: "experimental.cache_file.store_rdrc", label: "存储 RDRC", kind: .toggle),
            ]),
        ]
    }
}
