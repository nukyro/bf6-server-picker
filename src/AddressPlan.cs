using System;
using System.Collections.Generic;
using System.Net;
using System.Text.RegularExpressions;

namespace Bf6ServerPicker
{
    // Longest prefix wins when AWS advertises a local zone inside a larger region.
    public sealed class AddressPlan
    {
        private class Node
        {
            public Node Zero, One;
            public bool? Permit;
        }
        private readonly Node v4 = new Node(), v6 = new Node();

        /// <summary>
        /// Parse up to 16 distinct hosts. Normalize before counting so equivalent
        /// IPv6 spellings take a single slot. A bad token rejects the whole list.
        /// </summary>
        public static string[] ParseHosts(string input)
        {
            var hosts = new List<string>();
            foreach (var token in Regex.Split(input.Trim(), @"[\s,;]+"))
            {
                IPAddress address;
                if (!IPAddress.TryParse(token, out address) ||
                    (!token.Contains(":") && token != address.ToString()) ||
                    token.Contains("%") || token.Contains("[") || token.Contains("]") ||
                    IPAddress.IsLoopback(address) || address.IsIPv4MappedToIPv6 ||
                    address.Equals(IPAddress.Any) || address.Equals(IPAddress.IPv6Any) ||
                    address.IsIPv6Multicast || (address.GetAddressBytes().Length == 4 && address.GetAddressBytes()[0] >= 224))
                    throw new FormatException("Enter a valid IPv4 or IPv6 address without a port number.");
                string host = address.ToString();
                if (!hosts.Contains(host)) hosts.Add(host);
                if (hosts.Count > 16) throw new FormatException("Enter up to 16 addresses.");
            }
            return hosts.ToArray();
        }

        /// <summary>
        /// Record a subnet or a single host. A narrower prefix overrides its
        /// parent. If the same prefix appears twice, a block wins in either order.
        /// </summary>
        public void Add(string cidr, bool allow)
        {
            string[] parts = cidr.Split('/');
            byte[] bytes = IPAddress.Parse(parts[0]).GetAddressBytes();
            int bits = parts.Length == 1 ? bytes.Length * 8 : int.Parse(parts[1]);
            if (parts.Length > 2 || bits < 1 || bits > bytes.Length * 8)
                throw new FormatException("Invalid subnet.");
            Node current = bytes.Length == 4 ? v4 : v6;
            for (int i = 0; i < bits; i++)
            {
                if ((bytes[i / 8] & (128 >> (i % 8))) == 0)
                    current = current.Zero ?? (current.Zero = new Node());
                else
                    current = current.One ?? (current.One = new Node());
            }
            current.Permit = allow && (current.Permit ?? true);
        }

        // Emit only transitions, merging adjacent blocked subnets into one firewall range.
        private sealed class Writer
        {
            private readonly byte[] cursor;
            private byte[] start;
            private readonly List<string> ranges;
            public Writer(List<string> result, int size)
            {
                ranges = result;
                cursor = new byte[size];
            }
            private void Flush(byte[] end)
            {
                if (start == null) return;
                string a = new IPAddress(start).ToString(), b = new IPAddress(end).ToString();
                ranges.Add(a == b ? a : a + "-" + b);
                start = null;
            }
            public void Visit(Node node, int depth, bool allowed)
            {
                if (node != null && node.Permit.HasValue) allowed = node.Permit.Value;
                if (node == null || (node.Zero == null && node.One == null))
                {
                    if (!allowed && start == null) start = (byte[])cursor.Clone();
                    if (allowed && start != null)
                    {
                        byte[] end = (byte[])cursor.Clone();
                        for (int j = end.Length - 1; j >= 0; j--)
                        {
                            if (end[j] != 0) { end[j]--; break; }
                            end[j] = 255;
                        }
                        Flush(end);
                    }
                    return;
                }
                Visit(node.Zero, depth + 1, allowed);
                byte mask = (byte)(128 >> (depth % 8));
                cursor[depth / 8] |= mask;
                Visit(node.One, depth + 1, allowed);
                cursor[depth / 8] ^= mask;
            }
            public void Finish()
            {
                for (int i = 0; i < cursor.Length; i++) cursor[i] = 255;
                Flush(cursor);
            }
        }

        /// <summary>
        /// Return the inclusive IPv4 and IPv6 ranges to block. The location
        /// filter leaves unmatched networks open. Strict and IP filters close
        /// them. Loopback and unspecified addresses are excluded in both cases.
        /// </summary>
        public string[] BlockRanges(bool defaultAllow = false)
        {
            Add("0.0.0.0", true);
            Add("::", true);
            Add("127.0.0.0/8", true);
            Add("::1", true);
            var result = new List<string>();
            var ipv4 = new Writer(result, 4);
            var ipv6 = new Writer(result, 16);
            ipv4.Visit(v4, 0, defaultAllow);
            ipv4.Finish();
            ipv6.Visit(v6, 0, defaultAllow);
            ipv6.Finish();
            return result.ToArray();
        }
    }
}
