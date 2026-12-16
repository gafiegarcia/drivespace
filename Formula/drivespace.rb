# Homebrew formula. This repo is its own tap:
#   brew tap gafiegarcia/drivespace https://github.com/gafiegarcia/drivespace
#   brew install gafiegarcia/drivespace/drivespace
# For each release, point url at the new tag and update sha256
# (shasum -a 256 on the tag's .tar.gz).
class Drivespace < Formula
  desc "Free disk space used by downloaded Google Drive and Proton Drive files"
  homepage "https://github.com/gafiegarcia/drivespace"
  url "https://github.com/gafiegarcia/drivespace/archive/refs/tags/v3.1.0.tar.gz"
  sha256 "988386e0a4820ad247a4befbc392e92b03ed4f04e6d4c6e7ae443431e4b8bad0"
  license "MIT"
  head "https://github.com/gafiegarcia/drivespace.git", branch: "main"

  depends_on :macos

  def install
    system "swiftc", "-O", "-o", "drivespace", "drivespace.swift"
    bin.install "drivespace"
  end

  test do
    assert_match "drivespace #{version}", shell_output("#{bin}/drivespace --version")
  end
end
