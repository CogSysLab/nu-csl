# frozen_string_literal: true

# Build-time GitHub data for the Code page.
#
# Reads _data/repositories.yml, fetches repository and user metadata from the
# GitHub REST API and exposes it as:
#
#   site.data['code'] = {
#     'repos'        => [ { 'full_name', 'name', 'owner', 'description', 'html_url',
#                           'homepage', 'language', 'stargazers_count', 'forks_count',
#                           'pushed_at', 'topics', 'archived', 'fork' }, ... ],
#     'users'        => [ { 'login', 'name', 'avatar_url', 'html_url', 'public_repos' }, ... ],
#     'generated_at' => ISO 8601 timestamp
#   }
#
# Anything that cannot be fetched (no network, rate limit, missing token, time
# budget exhausted) falls back to the committed cache _data/repo_cache.json,
# which `python bin/update_repo_cache.py` regenerates. The build never fails and
# never writes files because of this plugin.
#
# Environment:
#   GITHUB_TOKEN          optional token (needed to read team repositories)
#   GITHUB_REPOS_OFFLINE  set to 1/true to skip the network and use the cache only

require 'net/http'
require 'json'
require 'uri'
require 'time'

module CslSite
  class GithubReposGenerator < Jekyll::Generator
    safe true
    priority :highest

    API_HOST = 'api.github.com'
    OPEN_TIMEOUT = 8
    READ_TIMEOUT = 8
    TIME_BUDGET = 60       # seconds for all requests of one build
    MEMO_TTL = 600         # reuse results across `jekyll serve` regenerations
    MAX_REDIRECTS = 3
    USER_AGENT = 'csl-jekyll-site (github_repos.rb)'

    REPO_FIELDS = %w[full_name name owner description html_url homepage language
                     stargazers_count forks_count pushed_at topics archived fork].freeze
    USER_FIELDS = %w[login name avatar_url html_url public_repos].freeze

    class << self
      attr_accessor :memo
    end

    def generate(site)
      config = site.data['repositories'].is_a?(Hash) ? site.data['repositories'] : {}
      memo_key = [config.to_a.inspect, ENV['GITHUB_TOKEN'].to_s.empty?, ENV['GITHUB_REPOS_OFFLINE'].to_s].hash
      memo = self.class.memo

      result =
        if memo && memo[:key] == memo_key && (monotonic - memo[:at]) < MEMO_TTL
          memo[:value]
        else
          value = build(site, config)
          self.class.memo = { key: memo_key, at: monotonic, value: value }
          value
        end

      site.data['code'] = result
      site.data['repositories_combined'] = combined(config, result)
    rescue StandardError => e
      warn_log("unexpected error (#{e.class}: #{e.message}); using cache only")
      begin
        fallback = cache_only(site, config || {})
        site.data['code'] = fallback
        site.data['repositories_combined'] = combined(config || {}, fallback)
      rescue StandardError => e2
        warn_log("cache fallback failed too (#{e2.class}: #{e2.message})")
        site.data['code'] = { 'repos' => [], 'users' => [], 'generated_at' => Time.now.utc.iso8601 }
      end
    end

    private

    # ------------------------------------------------------------------ build

    def build(site, config)
      @deadline = monotonic + TIME_BUDGET
      @token = ENV['GITHUB_TOKEN'].to_s.strip
      @token = nil if @token.empty?
      @offline = truthy?(ENV['GITHUB_REPOS_OFFLINE'])
      @requests = 0
      @failures = 0

      cache = load_cache(site)
      cache_repos = index_by(cache['repos'], 'full_name')
      cache_users = index_by(cache['users'], 'login')

      explicit = string_list(config['github_repos'])
      explicit_lc = explicit.map(&:downcase)
      excluded = string_list(config['exclude_repos']).map(&:downcase)
      logins = string_list(config['github_users'])

      # Team repositories (the list endpoint already returns full metadata).
      team_records = {}
      team_ok = false
      team = config['github_team']
      if team.is_a?(Hash) && !team['org'].to_s.empty? && !team['slug'].to_s.empty?
        list = get_paginated("/orgs/#{team['org']}/teams/#{team['slug']}/repos")
        if list
          team_ok = true
          list.each do |r|
            next unless r.is_a?(Hash) && r['full_name'] && !r['private']

            team_records[r['full_name'].downcase] = r
          end
        else
          warn_log("could not list team #{team['org']}/#{team['slug']} " \
                   '(needs a token with org read access); using cached repositories')
        end
      end

      candidates = explicit + team_records.values.map { |r| r['full_name'] }
      # Without a live team list, the cache stands in for it.
      candidates += cache_repos.values.map { |r| r['full_name'] } unless team_ok

      repos = []
      seen = {}
      candidates.each do |name|
        key = name.downcase
        next if seen[key]

        seen[key] = true
        raw = team_records[key]
        unless raw
          status, body = get_json("/repos/#{name}")
          if status == :not_found
            warn_log("#{name}: not found (deleted, renamed away or private); skipped")
            next
          end
          raw = body if status == :ok && body.is_a?(Hash)
        end
        raw ||= cache_repos[key]
        raw ||= minimal_repo(name)
        next if raw['private']

        rec = normalize_repo(raw)
        full = rec['full_name'].to_s.downcase
        if full != key
          next if seen[full]

          seen[full] = true
        end
        next if excluded.include?(full) || excluded.include?(key)
        next if rec['archived'] && !explicit_lc.include?(full) && !explicit_lc.include?(key)

        repos << rec
      end

      users = logins.map do |login|
        status, body = get_json("/users/#{login}")
        raw = body if status == :ok && body.is_a?(Hash)
        raw ||= cache_users[login.downcase]
        raw ||= minimal_user(login)
        normalize_user(raw)
      end

      if @failures.positive?
        warn_log("#{@failures} GitHub request(s) failed; used _data/repo_cache.json for those records")
      end
      Jekyll.logger.info('GitHub repos:', "#{repos.size} repositories, #{users.size} users " \
                                          "(#{@requests} API requests#{@token ? ', authenticated' : ''})")

      { 'repos' => sort_repos(repos), 'users' => users, 'generated_at' => Time.now.utc.iso8601 }
    end

    def cache_only(site, config)
      cache = load_cache(site)
      excluded = string_list(config['exclude_repos']).map(&:downcase)
      repos = Array(cache['repos']).select { |r| r.is_a?(Hash) && r['full_name'] }
                                   .reject { |r| excluded.include?(r['full_name'].downcase) }
                                   .map { |r| normalize_repo(r) }
      users = Array(cache['users']).select { |u| u.is_a?(Hash) && u['login'] }.map { |u| normalize_user(u) }
      { 'repos' => sort_repos(repos), 'users' => users,
        'generated_at' => (cache['generated_at'] || Time.now.utc.iso8601).to_s }
    end

    def combined(config, result)
      {
        'github_users' => Array(result['users']).map { |u| u['login'] },
        'github_organizations' => string_list(config['github_organizations']),
        'repo_description_lines_max' => config['repo_description_lines_max'] || 2,
        'github_repos' => Array(result['repos']).map { |r| r['full_name'] }
      }
    end

    # ------------------------------------------------------------------ records

    def normalize_repo(raw)
      rec = {}
      REPO_FIELDS.each { |f| rec[f] = raw[f] }
      rec['owner'] = rec['owner']['login'] if rec['owner'].is_a?(Hash)
      if rec['full_name'].to_s.include?('/')
        rec['owner'] ||= rec['full_name'].split('/', 2).first
        rec['name'] ||= rec['full_name'].split('/', 2).last
      end
      rec['html_url'] ||= "https://github.com/#{rec['full_name']}"
      rec['homepage'] = nil if rec['homepage'].to_s.strip.empty?
      rec['topics'] = Array(rec['topics']).map(&:to_s)
      rec['archived'] = rec['archived'] == true
      rec['fork'] = rec['fork'] == true
      rec['stargazers_count'] = rec['stargazers_count'].to_i
      rec['forks_count'] = rec['forks_count'].to_i
      rec
    end

    def normalize_user(raw)
      rec = {}
      USER_FIELDS.each { |f| rec[f] = raw[f] }
      rec['html_url'] ||= "https://github.com/#{rec['login']}"
      rec['avatar_url'] ||= "https://github.com/#{rec['login']}.png"
      rec
    end

    def minimal_repo(full_name)
      { 'full_name' => full_name }
    end

    def minimal_user(login)
      { 'login' => login }
    end

    def sort_repos(repos)
      repos.sort_by { |r| [-r['stargazers_count'].to_i, -time_value(r['pushed_at'])] }
    end

    def time_value(value)
      Time.iso8601(value.to_s).to_i
    rescue StandardError
      0
    end

    # ------------------------------------------------------------------ cache

    def load_cache(site)
      data = site.data['repo_cache']
      return data if data.is_a?(Hash)

      path = File.join(site.source, '_data', 'repo_cache.json')
      return {} unless File.file?(path)

      parsed = JSON.parse(File.read(path, encoding: 'UTF-8'))
      parsed.is_a?(Hash) ? parsed : {}
    rescue StandardError => e
      warn_log("could not read _data/repo_cache.json (#{e.class}: #{e.message})")
      {}
    end

    def index_by(list, field)
      Array(list).each_with_object({}) do |item, acc|
        acc[item[field].to_s.downcase] = item if item.is_a?(Hash) && item[field]
      end
    end

    # ------------------------------------------------------------------ http

    # Returns an array of all items, or nil on any failure.
    def get_paginated(path)
      items = []
      page = 1
      loop do
        status, body = get_json("#{path}?per_page=100&page=#{page}")
        return nil unless status == :ok && body.is_a?(Array)

        items.concat(body)
        return items if body.size < 100 || page >= 20

        page += 1
      end
    end

    # Returns [:ok, parsed_json], [:not_found, nil] or [:error, nil]. Never raises.
    def get_json(path)
      return [:error, nil] if @offline

      uri = URI::HTTPS.build(host: API_HOST, path: path.split('?', 2).first,
                             query: path.split('?', 2)[1])
      response = nil
      (MAX_REDIRECTS + 1).times do
        response = request(uri)
        return failed(path, 'time budget exhausted or request error') unless response
        break unless response.is_a?(Net::HTTPRedirection) && response['location']

        uri = URI.join(uri.to_s, response['location'])
        return failed(path, 'redirect left api.github.com') unless uri.host == API_HOST
      end

      case response.code.to_i
      when 200
        [:ok, JSON.parse(response.body.to_s)]
      when 404
        [:not_found, nil]
      when 401
        if @token
          warn_log('GITHUB_TOKEN was rejected (expired?); retrying without it')
          @token = nil
          get_json(path)
        else
          failed(path, 'HTTP 401')
        end
      when 403, 429
        if response.code.to_i == 429 || response['x-ratelimit-remaining'] == '0' || response['retry-after']
          # Rate limited: stop hitting the API for this build.
          @offline = true
          failed(path, "HTTP #{response.code} (rate limited); remaining requests skipped")
        else
          # Plain 403 (e.g. the Actions token cannot read org teams): only this request fails.
          failed(path, "HTTP #{response.code} (forbidden)")
        end
      else
        failed(path, "HTTP #{response.code}")
      end
    rescue StandardError => e
      failed(path, "#{e.class}: #{e.message}")
    end

    def request(uri)
      remaining = @deadline - monotonic
      if remaining < 1
        @offline = true
        warn_log("time budget of #{TIME_BUDGET}s exhausted; remaining records come from the cache")
        return nil
      end

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = [OPEN_TIMEOUT, remaining].min
      http.read_timeout = [READ_TIMEOUT, remaining].min
      http.ssl_timeout = [OPEN_TIMEOUT, remaining].min

      req = Net::HTTP::Get.new(uri)
      req['Accept'] = 'application/vnd.github+json'
      req['X-GitHub-Api-Version'] = '2022-11-28'
      req['User-Agent'] = USER_AGENT
      req['Authorization'] = "Bearer #{@token}" if @token

      @requests += 1
      http.start { |conn| conn.request(req) }
    rescue StandardError => e
      warn_log("request to #{uri} failed (#{e.class}: #{e.message})")
      nil
    end

    def failed(path, reason)
      @failures += 1
      Jekyll.logger.debug('GitHub repos:', "#{path}: #{reason}")
      [:error, nil]
    end

    # ------------------------------------------------------------------ utils

    def string_list(value)
      Array(value).map { |v| v.to_s.strip }.reject(&:empty?)
    end

    def truthy?(value)
      %w[1 true yes on].include?(value.to_s.strip.downcase)
    end

    def warn_log(message)
      Jekyll.logger.warn('GitHub repos:', message)
    end

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
