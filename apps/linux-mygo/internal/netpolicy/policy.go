package netpolicy

import (
	"fmt"
	"net"
	"net/url"
	"strings"
)

// Validate rejects non-HTTP URLs and hosts that point at the local machine,
// link-local addresses, or private networks. Hostname targets are checked by
// name; literal IPs are checked by range. DNS rebinding is out of scope.
func Validate(raw string) error {
	parsed, err := url.Parse(raw)
	if err != nil {
		return fmt.Errorf("url: %w", err)
	}
	return ValidateURL(parsed)
}

// ValidateURL is Validate for an already parsed URL.
func ValidateURL(u *url.URL) error {
	if u == nil {
		return fmt.Errorf("missing url")
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return fmt.Errorf("only http and https URLs are allowed")
	}
	host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".")
	if host == "" || blockedName(host) {
		return fmt.Errorf("url host is not allowed")
	}
	if ip := net.ParseIP(host); ip != nil && blockedIP(ip) {
		return fmt.Errorf("url host is not allowed")
	}
	return nil
}

func blockedName(host string) bool {
	switch host {
	case "localhost", "localhost.localdomain", "metadata.google.internal":
		return true
	}
	return strings.HasSuffix(host, ".localhost") || strings.HasSuffix(host, ".local")
}

func blockedIP(ip net.IP) bool {
	if ip.IsLoopback() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsMulticast() || ip.IsUnspecified() {
		return true
	}
	private := []string{
		"10.0.0.0/8",
		"172.16.0.0/12",
		"192.168.0.0/16",
		"100.64.0.0/10",
		"169.254.0.0/16",
		"fc00::/7",
	}
	for _, cidr := range private {
		_, network, err := net.ParseCIDR(cidr)
		if err == nil && network.Contains(ip) {
			return true
		}
	}
	return false
}
