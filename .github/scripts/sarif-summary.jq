# Turn a Trivy SARIF file into markdown table rows, one per unique finding.
# Usage: jq -r -f .github/scripts/sarif-summary.jq trivy-<label>.sarif
[.runs[].results[].message.text
 | capture("Package: (?<pkg>[^\n]+)\nInstalled Version: (?<ver>[^\n]+)\nVulnerability (?<id>[^\n]+)\nSeverity: (?<sev>[^\n]+)\nFixed Version: (?<fix>[^\n]*)")]
| unique_by([.id, .pkg, .ver])
| sort_by(.sev, .id)
| .[] | "| \(.id) | \(.sev) | \(.pkg) | \(.ver) | \(if .fix == "" then "none" else .fix end) |"
