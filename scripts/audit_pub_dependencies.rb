#!/usr/bin/env ruby
# Read-only lockfile audit against OSV.dev. No dependency installation or project mutation.
require "yaml"
require "json"
require "net/http"
require "uri"
require "time"

LOCKFILE = "pubspec.lock"
ENDPOINT = URI("https://api.osv.dev/v1/querybatch")
VULN_BASE = URI("https://api.osv.dev/v1/vulns/")

def request_json(uri, body = nil, attempts: 3)
  attempts.times do |index|
    begin
      request = body ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
      request["Content-Type"] = "application/json" if body
      request.body = JSON.generate(body) if body
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                                 open_timeout: 15, read_timeout: 45) do |http|
        http.request(request)
      end
      code = response.code.to_i
      return JSON.parse(response.body) if code.between?(200, 299)
      raise "HTTP #{code}: #{response.body[0, 500]}" unless code == 429 || code >= 500
      raise "Transient HTTP #{code}: #{response.body[0, 300]}"
    rescue StandardError => e
      raise if index == attempts - 1
      warn "OSV request retry #{index + 1}/#{attempts}: #{e.class}"
      sleep(2**index)
    end
  end
end

abort "pubspec.lock is missing" unless File.file?(LOCKFILE)
lock = YAML.safe_load(File.read(LOCKFILE), permitted_classes: [], permitted_symbols: [], aliases: true)
packages = lock.fetch("packages")
hosted = packages.filter_map do |name, metadata|
  next unless metadata["source"] == "hosted"
  { "name" => name, "version" => metadata.fetch("version"),
    "dependency" => metadata.fetch("dependency", "unknown") }
end

abort "No hosted Pub packages found; refusing to report a false clean result" if hosted.empty?

findings = []
hosted.each_slice(100) do |batch|
  queries = batch.map do |pkg|
    { "package" => { "name" => pkg["name"], "ecosystem" => "Pub" },
      "version" => pkg["version"] }
  end
  response = request_json(ENDPOINT, { "queries" => queries })
  results = response.fetch("results")
  abort "OSV response count mismatch; audit is incomplete" unless results.length == batch.length

  results.each_with_index do |result, index|
    pkg = batch[index]
    vuln_items = Array(result["vulns"])
    findings.concat(vuln_items.map { |v| { "package" => pkg, "id" => v.fetch("id") } })
    # Follow per-package pagination so a large result set cannot be mistaken for clean.
    token = result["next_page_token"]
    while token
      page = request_json(ENDPOINT, { "queries" => [queries[index].merge("page_token" => token)] })
      page_result = page.fetch("results").fetch(0)
      Array(page_result["vulns"]).each do |v|
        findings << { "package" => pkg, "id" => v.fetch("id") }
      end
      token = page_result["next_page_token"]
    end
  end
end

findings.uniq! { |f| [f["package"]["name"], f["package"]["version"], f["id"]] }
findings.each do |finding|
  uri = URI.join(VULN_BASE, URI.encode_www_form_component(finding["id"]))
  finding["advisory"] = request_json(uri)
end

report = {
  "generated_at" => Time.now.utc.iso8601,
  "source" => "OSV.dev",
  "ecosystem" => "Pub",
  "lockfile" => LOCKFILE,
  "hosted_packages_scanned" => hosted.length,
  "packages" => hosted,
  "non_hosted_packages_skipped" => packages.length - hosted.length,
  "skipped_packages" => packages.filter_map { |name, metadata|\n    next if metadata["source"] == "hosted"\n    { "name" => name, "source" => metadata["source"],\n      "dependency" => metadata.fetch("dependency", "unknown") }\n  },
  "findings" => findings
}
File.write("osv-pub-dependency-audit.json", JSON.pretty_generate(report) + "\n")
puts "OSV Pub dependency audit: #{hosted.length} hosted package versions scanned."
if findings.empty?
  puts "No known OSV advisories matched the locked hosted package versions."
else
  findings.each do |f|
    puts "ADVISORY #{f['id']} — #{f['package']['name']} #{f['package']['version']} (#{f['package']['dependency']})"
    puts "  #{f.dig('advisory', 'summary')}"
  end
  warn "#{findings.length} advisory match(es) found. Review full osv-pub-dependency-audit.json."
  exit 1
end
