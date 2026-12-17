# SqmParser.ps1
# Shared by Remove-ObsoleteMods.ps1 and ..\Repair-MissionText.ps1.
# Fast string-aware class tree parser for mission.sqm (compiled once per session).
if (-not ('GolSqm.Parser' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System.Collections.Generic;
using System.Text.RegularExpressions;
namespace GolSqm {
    public class Node {
        public string Name; public int Start, NameStart, Open, Close = -1, Parent = -1;
        public List<int> Children = new List<int>();
    }
    public static class Parser {
        static readonly Regex Tok = new Regex("\"(?:[^\"]|\"\")*\"|\\bclass[ \\t\\r\\n]+([A-Za-z_][A-Za-z0-9_]*)(?=[ \\t\\r\\n]*\\{)|[{}]", RegexOptions.Compiled);
        public static List<Node> Parse(string text) {
            var nodes = new List<Node>(); var braces = new Stack<int>(); var named = new Stack<int>(); Node pending = null;
            for (Match m = Tok.Match(text); m.Success; m = m.NextMatch()) {
                char c = text[m.Index];
                if (c == '"') continue;
                if (c == '{') {
                    if (pending != null) {
                        pending.Open = m.Index;
                        if (named.Count > 0) pending.Parent = named.Peek();
                        int idx = nodes.Count; nodes.Add(pending);
                        if (pending.Parent >= 0) nodes[pending.Parent].Children.Add(idx);
                        named.Push(idx); braces.Push(idx); pending = null;
                    } else braces.Push(-1);
                } else if (c == '}') {
                    if (braces.Count == 0) throw new System.Exception("Unbalanced '}' at offset " + m.Index);
                    int idx = braces.Pop();
                    if (idx >= 0) { nodes[idx].Close = m.Index; named.Pop(); }
                } else {
                    pending = new Node { Name = m.Groups[1].Value, Start = m.Index, NameStart = m.Groups[1].Index };
                }
            }
            if (braces.Count != 0) throw new System.Exception("Unbalanced braces in mission.sqm");
            return nodes;
        }
        // Innermost class node whose body contains offset.
        public static int Owner(List<Node> nodes, int offset) {
            int best = -1;
            for (int i = 0; i < nodes.Count; i++) {
                if (nodes[i].Open > offset) break;
                if (offset < nodes[i].Close) best = i;
            }
            return best;
        }
        // First match in the node body, ignoring nested classes.
        public static Match FindDirect(string text, List<Node> nodes, int idx, Regex rx) {
            Node n = nodes[idx]; int pos = n.Open + 1; Match m;
            foreach (int c in n.Children) {
                Node ch = nodes[c];
                if (ch.Start > pos) { m = rx.Match(text, pos, ch.Start - pos); if (m.Success) return m; }
                pos = ch.Close + 1;
            }
            if (n.Close > pos) { m = rx.Match(text, pos, n.Close - pos); if (m.Success) return m; }
            return null;
        }
        public static int[] LineStarts(string text) {
            var list = new List<int> { 0 };
            for (int i = 0; i < text.Length; i++) if (text[i] == '\n') list.Add(i + 1);
            return list.ToArray();
        }
    }
}
'@
}
