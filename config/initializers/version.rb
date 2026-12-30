module Sure
  # Where people using this app can get its source code, which the AGPL requires
  # a modified version to offer them.
  SOURCE_URL = "https://github.com/kreamedkhaks/sure-finplan"

  class << self
    def version
      Calver.new(version_string)
    end

    def commit_sha
      if Rails.env.production?
        ENV["BUILD_COMMIT_SHA"]
      else
        # Pages read this several times each, and every call starts a process.
        @commit_sha ||= `git rev-parse HEAD`.chomp
      end
    rescue Errno::ENOENT
      nil
    end

    private
      def version_string
        stripped_content = Rails.root.join(".sure-version").read.strip
        stripped_content.presence || "0.0.0-dev.#{commit_sha.presence || 'unknown'}"
      rescue Errno::ENOENT
        "0.0.0-dev.#{commit_sha.presence || 'unknown'}"
      end
  end
end
