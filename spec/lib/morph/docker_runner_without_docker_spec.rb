# typed: false
# frozen_string_literal: true

require "spec_helper"

# CI skips the :docker specs in docker_runner_spec.rb. These cover the same code
# there, by standing in for Docker and checking what morph sends to it and does
# with its answers.
describe Morph::DockerRunner do
  let(:base_image) { instance_double(Docker::Image, id: "sha256:base", info: { "RepoTags" => ["openaustralia/buildstep:heroku-24"] }) }
  let(:container) { instance_double(Docker::Container, start: nil, archive_in_stream: nil, delete: nil) }
  let(:output) { [] }

  def record_output
    ->(_timestamp, stream, text) { output << [stream, text] }
  end

  describe ".update_docker_images!" do
    it "pulls the buildstep images" do
      allow(Docker::Image).to receive(:create).and_return(base_image)
      described_class.update_docker_images!
      expect(Docker::Image).to have_received(:create).with(hash_including("fromImage" => "openaustralia/buildstep"))
    end
  end

  describe ".compile_and_start_run" do
    subject(:start_run) { described_class.compile_and_start_run(repo_path: "default_files/python/template", **options, &record_output) }

    let(:options) { {} }

    before do
      allow(Docker::Image).to receive(:get).and_return(base_image)
      allow(Docker::Image).to receive(:build_from_tar)
        .and_yield("#{{ stream: "Build output\n" }.to_json}\n").and_return(instance_double(Docker::Image, id: "sha256:built"))
      allow(Docker::Network).to receive(:get)
      allow(Docker::Container).to receive(:create).and_return(container)
    end

    def have_sent(request)
      have_received(:create).with(hash_including(request))
    end

    it { is_expected.to eq container }

    it "uses the default platform" do
      start_run
      expect(Docker::Image).to have_received(:get).with("openaustralia/buildstep:cedar-14")
    end

    it "runs the image that it built" do
      start_run
      expect(Docker::Container).to have_sent("Image" => "sha256:built")
    end

    it "sends the seccomp profile" do
      start_run
      expect(Docker::Container)
        .to have_sent("HostConfig" => hash_including("SecurityOpt" => ["seccomp=#{File.read('config/chrome.json')}"]))
    end

    it "joins the morph network" do
      start_run
      expect(Docker::Container).to have_sent("HostConfig" => hash_including("NetworkMode" => "morph"))
    end

    it "starts the container" do
      start_run
      expect(container).to have_received(:start)
    end

    it "says what it's doing" do
      start_run
      expect(output).to eq [[:internalout, "Injecting configuration and compiling...\n"],
                            [:internalout, "Build output\n"],
                            [:internalout, "Injecting scraper and running...\n"]]
    end

    context "with a platform" do
      let(:options) { { platform: "heroku-24" } }

      it "uses that platform" do
        start_run
        expect(Docker::Image).to have_received(:get).with("openaustralia/buildstep:heroku-24")
      end
    end

    context "with the proxy disabled" do
      let(:options) { { disable_proxy: true } }

      it "doesn't join the morph network" do
        start_run
        expect(Docker::Container).to have_sent("HostConfig" => hash_excluding("NetworkMode"))
      end
    end

    context "with environment variables" do
      let(:options) { { env_variables: { "MORPH_COLOUR" => "green" } } }

      it "passes them to the container" do
        start_run
        expect(Docker::Container).to have_sent("Env" => include("MORPH_COLOUR=green"))
      end
    end

    context "when the build fails" do
      before { allow(Docker::Image).to receive(:build_from_tar).and_raise(Docker::Error::UnexpectedResponseError) }

      it { is_expected.to be_nil }

      it "doesn't create a container" do
        start_run
        expect(Docker::Container).not_to have_received(:create)
      end
    end
  end

  describe ".create_morph_network" do
    before { allow(Docker::Network).to receive(:create) }

    context "when the network exists" do
      before { allow(Docker::Network).to receive(:get) }

      it "doesn't create it again" do
        described_class.create_morph_network
        expect(Docker::Network).not_to have_received(:create)
      end
    end

    context "when the network doesn't exist" do
      before { allow(Docker::Network).to receive(:get).and_raise(Docker::Error::NotFoundError) }

      it "keeps scrapers apart from each other" do
        described_class.create_morph_network
        expect(Docker::Network).to have_received(:create)
          .with("morph", hash_including("Options" => hash_including("com.docker.network.bridge.enable_icc" => "false")))
      end
    end
  end

  describe ".attach_to_run" do
    subject(:attach) { described_class.attach_to_run(container, since, &record_output) }

    let(:since) { nil }
    let(:logs) do
      [[:stdout, "2026-01-01T00:00:01.000000000Z first\n"],
       [:stderr, "2026-01-01T00:00:02.000000000Z second\n"]]
    end

    before do
      allow(container).to receive(:streaming_logs) { |_params, &block| logs.each { |log| block.call(*log) } }
    end

    it "passes on each line without its time" do
      attach
      expect(output).to eq [[:stdout, "first\n"], [:stderr, "second\n"]]
    end

    context "with a time to start from" do
      let(:since) { Time.utc(2026, 1, 1, 0, 0, 1) }

      it "skips lines up to that time" do
        attach
        expect(output).to eq [[:stderr, "second\n"]]
      end

      it "asks Docker for lines since then" do
        attach
        expect(container).to have_received(:streaming_logs).with(hash_including(since: since.to_f))
      end
    end

    context "with too many lines" do
      let(:logs) { [[:stderr, "2026-01-01T00:00:01.000000000Z limit_output.rb: Too many lines of output!\n"]] }

      it "explains why the output stops" do
        attach
        expect(output).to contain_exactly([:internalerr, a_string_including("Your scraper will continue uninterrupted")])
      end
    end

    context "with invalid UTF-8" do
      let(:logs) { [[:stdout, "2026-01-01T00:00:01.000000000Z caf\xE9\n"]] }

      it "replaces the invalid characters" do
        attach
        expect(output).to eq [[:stdout, "caf\uFFFD\n"]]
      end
    end

    context "when Docker times out" do
      before { allow(container).to receive(:streaming_logs).and_raise(Docker::Error::TimeoutError) }

      it { expect { attach }.to raise_error described_class::LongRunningScraper }
    end
  end

  describe ".finish" do
    subject(:result) { described_class.finish(container, ["data.sqlite"]) }

    let(:files) { { "/app/data.sqlite" => "rows", "/app/time.output" => "\tUser time (seconds): 1.50\n" } }

    # Docker returns each file in a tar archive
    def tar_of(name, content)
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, name), content)
        Morph::DockerUtils.create_tar(dir)
      end
    end

    before do
      allow(container).to receive(:json).and_return("State" => { "ExitCode" => 3 })
      allow(container).to receive(:archive_out) do |path, &block|
        raise Docker::Error::NotFoundError unless files.key?(path)

        block.call(tar_of(File.basename(path), files[path]))
      end
    end

    it "returns the exit code" do
      expect(result.status_code).to eq 3
    end

    it "returns the files" do
      expect(result.files.transform_values(&:read)).to eq("data.sqlite" => "rows")
    end

    it "returns the time that it took" do
      expect(result.time_params).to include(utime: 1.5)
    end

    it "removes the container" do
      result
      expect(container).to have_received(:delete).with(force: true)
    end

    context "without any files" do
      let(:files) { {} }

      it "returns nothing for the file" do
        expect(result.files).to eq("data.sqlite" => nil)
      end

      it "returns no times" do
        expect(result.time_params).to be_nil
      end
    end
  end

  describe ".compile" do
    subject(:compile) { described_class.compile(base_image, "default_files/python/template") { |text| output << text } }

    let(:built_image) { instance_double(Docker::Image, id: "sha256:built") }
    let(:build_files) { {} }

    before do
      allow(Docker::Image).to receive(:build_from_tar) do |tar, _options, _connection, &block|
        Dir.mktmpdir do |dir|
          Morph::DockerUtils.extract_tar_file(tar.path, dir)
          build_files.replace(dockerfile: File.read(File.join(dir, "Dockerfile")), app: Dir.children(File.join(dir, "app")))
        end
        ["Step 1/7 : FROM openaustralia/buildstep\n", " ---> 0123456789ab\n", "-----> Python app detected\n"]
          .each { |line| block.call("#{{ stream: line }.to_json}\n") }
        built_image
      end
    end

    it { is_expected.to eq built_image }

    it "builds on the buildstep image" do
      compile
      expect(build_files[:dockerfile]).to include("FROM openaustralia/buildstep:heroku-24\n")
    end

    it "sends the scraper's config" do
      compile
      expect(build_files[:app]).to include("requirements.txt")
    end

    # So that Docker can reuse the build when only the code changes
    it "leaves out the scraper's code" do
      compile
      expect(build_files[:app]).not_to include("scraper.py")
    end

    it "hides Docker's own output" do
      compile
      expect(output).to eq ["-----> Python app detected\n"]
    end
  end

  describe ".dockerfile_contents_from_commands" do
    context "without an image name" do
      let(:base_image) { instance_double(Docker::Image, id: "sha256:base", info: {}) }

      it do
        expect { described_class.dockerfile_contents_from_commands(base_image, []) }
          .to raise_error "Image sha256:base has no repository name"
      end
    end
  end
end
