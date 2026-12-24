module MaxMinder
  # One reader for the process, read into memory: safe to share across threads and, unlike
  # the default file mode, after Puma forks. Opened at boot so workers share its memory.
  def self.reader
    @reader ||= (MaxMind::GeoIP2::Reader.new(database: 'GeoLite2-City.mmdb', mode: MaxMind::DB::MODE_MEMORY) if File.exist?('GeoLite2-City.mmdb'))
  end

  def self.upload
    uri = URI.parse('https://download.maxmind.com/geoip/databases/GeoLite2-City/download?suffix=tar.gz')
    request = Net::HTTP::Get.new(uri)
    request.basic_auth(ENV['MAX_MIND_USER_ID'], ENV['MAX_MIND_LICENSE_KEY'])

    response = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 60) do |http|
      http.request(request)
    end

    location = response['location']
    redirect_uri = URI.parse(location)
    redirect_response = Net::HTTP.start(redirect_uri.hostname, redirect_uri.port, use_ssl: true, open_timeout: 10, read_timeout: 60) do |http|
      http.request(Net::HTTP::Get.new(redirect_uri))
    end

    File.write('geolite2-city.tar.gz', redirect_response.body)
    `tar -xzf geolite2-city.tar.gz`
    `mv GeoLite2-City_*/GeoLite2-City.mmdb .`
    `rm -rf GeoLite2-City_* geolite2-city.tar.gz`

    return unless (upload = Upload.find_by(file_name: 'GeoLite2-City.mmdb'))

    upload.file = File.open('GeoLite2-City.mmdb')
    upload.save
  end

  def self.download
    return unless (upload = Upload.find_by(file_name: 'GeoLite2-City.mmdb'))

    File.binwrite('GeoLite2-City.mmdb', upload.file.data)
  end
end
