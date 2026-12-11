#!/usr/bin/env ruby
# Gets the GMAIL_REFRESH_TOKEN script/gmail_mcp.rb needs: a refresh token with the gmail.modify scope for the inbox the
# user query replies workflow drafts in. Sign in as that inbox's account in the browser it opens. The token goes to
# stdout and everything else to stderr, so it can go straight into the secret without being shown:
#
#   GMAIL_CLIENT_ID=... GMAIL_CLIENT_SECRET=... ruby script/gmail_refresh_token.rb | \
#     gh secret set GMAIL_REFRESH_TOKEN -R stephenreid321/dandelion-replies
#
# The OAuth client must be a Desktop app client, which accepts any loopback port as its redirect. Make it in a Google
# Cloud project of the inbox's own Workspace, with an Internal consent screen: an External app in testing gives refresh
# tokens that expire after 7 days. Only the standard library, like gmail_mcp.rb
require 'json'
require 'net/http'
require 'securerandom'
require 'socket'
require 'uri'

SCOPE = 'https://www.googleapis.com/auth/gmail.modify'.freeze

client_id = ENV.fetch('GMAIL_CLIENT_ID')
client_secret = ENV.fetch('GMAIL_CLIENT_SECRET')

server = TCPServer.new('127.0.0.1', 0)
redirect_uri = "http://127.0.0.1:#{server.addr[1]}"
state = SecureRandom.hex(16)

auth_url = "https://accounts.google.com/o/oauth2/v2/auth?#{URI.encode_www_form(
  client_id: client_id, redirect_uri: redirect_uri, response_type: 'code', scope: SCOPE,
  access_type: 'offline', prompt: 'consent', state: state
)}"
warn "Open this and sign in as the inbox's account:\n\n#{auth_url}\n"
system('open', auth_url, err: File::NULL) if RUBY_PLATFORM.include?('darwin')

params = nil
loop do
  client = server.accept
  request_line = client.gets.to_s
  query = URI(request_line.split[1].to_s).query.to_s
  params = URI.decode_www_form(query).to_h
  client.print "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n" \
               "#{params['code'] ? 'Done: you can close this tab.' : 'No code in this request.'}"
  client.close
  break if params['code'] || params['error']
end
server.close

abort "Google said: #{params['error']}" if params['error']
abort 'The state that came back is not the one sent, so the code was not used' unless params['state'] == state

res = Net::HTTP.post_form(URI('https://oauth2.googleapis.com/token'), code: params['code'], client_id: client_id,
                                                                      client_secret: client_secret,
                                                                      redirect_uri: redirect_uri,
                                                                      grant_type: 'authorization_code')
abort "Couldn't exchange the code: #{res.code} #{res.body}" unless res.is_a?(Net::HTTPSuccess)

token = JSON.parse(res.body)
abort "No refresh token came back (scopes: #{token['scope']})" unless token['refresh_token']
abort "The token doesn't have #{SCOPE} (scopes: #{token['scope']})" unless token['scope'].to_s.split.include?(SCOPE)

warn 'Got a refresh token'
puts token['refresh_token']
