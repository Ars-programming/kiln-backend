require "test_helper"

# Static checks (Docker is not needed): the image must expose the port Puma listens on.
class DockerfileTest < ActiveSupport::TestCase
  DOCKERFILE = Rails.root.join("Dockerfile").read
  PUMA = Rails.root.join("config/puma.rb").read

  def puma_default_port
    PUMA[/^port ENV\.fetch\("PORT", (\d+)\)/, 1] || flunk("default port not found in config/puma.rb")
  end

  def final_stage
    DOCKERFILE.split(/^FROM /).last
  end

  test "final image sets PORT to Puma's default port" do
    assert_equal puma_default_port, final_stage[/^ENV PORT="(\d+)"/, 1]
  end

  test "EXPOSE matches the port Puma listens on" do
    assert_equal [ puma_default_port ], final_stage.scan(/^EXPOSE (\d+)/).flatten
  end

  test "the documented docker run maps the same container port" do
    assert_match(/^# docker run .*-p 80:#{puma_default_port} /, DOCKERFILE)
  end
end
