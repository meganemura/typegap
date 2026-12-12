# frozen_string_literal: true
# rbs_inline: enabled

module Typegap
  # Type checks a project the way `steep check` does, from its Steepfile, and
  # hands each Ruby file's typing to a block. It reads Steep's own service
  # instead of re-implementing inference, so a finding means what Steep
  # inferred. That service is not a public API, so this file is the one place
  # that touches it.
  class Project
    class IncompleteTyping < StandardError
    end

    attr_reader :root #: String

    # @rbs @loaded: bool

    # @rbs root: String
    def initialize(root) #: void
      @root = File.expand_path(root)
      steepfile = File.join(@root, "Steepfile")
      raise ArgumentError, "no Steepfile in #{@root}" unless File.file?(steepfile)

      @steep = Steep::Project.new(steepfile_path: Pathname(steepfile))
      Steep::Project::DSL.parse(@steep, File.read(steepfile), filename: steepfile)
      @service = Steep::Services::TypeCheckService.new(project: @steep)
      @loaded = false
    end

    # Each Ruby source file of a target, relative to the root, with its typing
    # and the RBS definition builder of its target. A file Steep could not
    # type (a syntax error) is skipped: `steep check` reports it.
    #
    # @rbs paths: Array[String]
    # @rbs &block: (String, untyped, untyped) -> void
    #: (?Array[String]) { (String, untyped, untyped) -> void } -> void
    def each_typing(paths = [], &block)
      load
      wanted = paths.map { relative(_1) }
      # Match the Steepfile's own source list. A trailing slash keeps
      # lib_extra out of lib, and overlapping selections visit a file once.
      prefixes = wanted.map { _1 == "." ? "" : "#{_1}/" }
      source_paths.each do |path|
        next unless wanted.empty? || wanted.include?(path.to_s) || path.to_s.start_with?(*prefixes)

        target = @steep.target_for_source_path(path) or next
        typecheck(path, target)
        typing = @service.source_files.fetch(path).typing or next
        block.call(path.to_s, typing, @service.signature_services.fetch(target.name).latest_builder)
      end
    end

    # The signature files under sig/, which hold this project's own types.
    # Stubs of other gems (sig-deps/ and the like) are not this project's to fix.
    #: () -> Array[String]
    def own_signature_paths
      load
      @changes.keys.map(&:to_s).select { _1.end_with?(".rbs") && _1.start_with?("sig/") }.sort
    end

    private

    # Steep 2.1 can log a fatal error when unpacking a block parameter,
    # then return a typing with untyped parameters and no diagnostics.
    # Observe the call itself on this thread, without changing the logger
    # or depending on its output, format, or level.
    #: (Pathname path, untyped target) -> void
    def typecheck(path, target)
      logger = Steep.logger
      thread = Thread.current
      fatal = false #: bool
      # With a method target, TracePoint also fires on other threads.
      trace = TracePoint.new(:call) { |event| fatal = true if Thread.current.equal?(thread) && event.self.equal?(logger) }
      trace.enable(target: logger.method(:fatal), target_thread: thread) do
        @service.typecheck_source(path: path, target: target)
      end
      raise IncompleteTyping, "Steep reported a fatal error while checking #{path}" if fatal
    end

    #: () -> void
    def load
      return if @loaded

      @changes = {}
      Dir.glob("**/*.{rb,rbs}", base: @root).each do |file|
        path = Pathname(file)
        next unless @steep.targets.any? { _1.possible_source_file?(path) || _1.possible_signature_file?(path) }

        @changes[path] = [Steep::Services::ContentChange.string(File.read(File.join(@root, file)))]
      end
      @service.update(changes: @changes)
      @loaded = true
    end

    #: () -> Array[Pathname]
    def source_paths = @changes.keys.select { _1.extname == ".rb" }.sort

    # @rbs path: String
    #: (String) -> String
    def relative(path)
      full = File.expand_path(path, Dir.pwd)
      full = File.expand_path(path, @root) unless full == @root || full.start_with?("#{@root}/")
      full == @root ? "." : full.delete_prefix("#{@root}/")
    end
  end
end
