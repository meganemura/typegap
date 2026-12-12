# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "stringio"
require "tmpdir"

class CLITest < Minitest::Test
  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    status = Typegap::CLI.new(out: out, err: err).run(argv)
    [status, out.string, err.string]
  end

  def test_findings_exit_1_with_one_line_each
    status, out, err = run_cli("--root", File.join(Fixtures::DIR, "gaps"), "--only", "PreferFind,MisusedSplat")
    assert_equal 1, status
    assert_equal <<~TEXT, out
      lib/shop.rb:54:5: PreferFind: `select { ... }.first` on Array builds a whole list to take one; use `find { ... }`
      lib/shop.rb:55:6: MisusedSplat: `opts` is `::Hash[::Symbol, ::Integer]`; `*` splits it into [key, value] pairs. Use `**` for keywords
    TEXT
    assert_equal "2 findings\n", err
  end

  def test_json_prints_one_object_per_finding
    _, out, err = run_cli("--root", File.join(Fixtures::DIR, "gaps"), "--json", "--only", "PreferFind")
    assert_equal [{ "path" => "lib/shop.rb", "line" => 54, "column" => 5, "rule" => "PreferFind",
                    "message" => "`select { ... }.first` on Array builds a whole list to take one; use `find { ... }`" }],
                 out.lines.map { JSON.parse(_1) }
    assert_equal "", err
  end

  def test_no_finding_exits_0
    status, out, err = run_cli("--root", File.join(Fixtures::DIR, "clean"))
    assert_equal [0, "", "0 findings\n"], [status, out, err]
  end

  def test_a_fatal_inference_error_is_not_a_clean_run_even_with_logging_off
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "Steepfile"), <<~RUBY)
        target :app do
          check "lib"
          signature "sig"
        end
      RUBY
      Dir.mkdir(File.join(dir, "lib"))
      Dir.mkdir(File.join(dir, "sig"))
      File.write(File.join(dir, "sig/demo.rbs"), <<~RBS)
        class Demo
          def run: (Array[Array[nil] | [String, String]]) -> Array[Symbol?]
        end
      RBS
      File.write(File.join(dir, "lib/demo.rb"), <<~RUBY)
        class Demo
          def run(rows) = rows.map { |(first, second)| first && :kept }
        end
      RUBY
      File.write(File.join(dir, "lib/ok.rb"), "1 + 2\n")
      Steep.logger.with_level(Logger::UNKNOWN) do
        status, out, err = run_cli("--root", dir, "--json")
        assert_equal [2, "", "typegap: Steep reported a fatal error while checking lib/demo.rb\n"], [status, out, err]
        assert_equal [0, "", "0 findings\n"], run_cli("--root", dir, "lib/ok.rb")
      end
    end
  end

  def test_another_threads_fatal_call_does_not_fail_this_check
    project = Typegap::Project.new(File.join(Fixtures::DIR, "clean"))
    service = project.instance_variable_get(:@service)
    def service.typecheck_source(path:, target:)
      Thread.new { Steep.logger.with_level(Logger::UNKNOWN) { Steep.logger.fatal("another check") } }.value
      super
    end

    paths = []
    project.each_typing(["lib/pairs.rb"]) { |path, _, _| paths << path }
    assert_equal ["lib/pairs.rb"], paths
  end

  def test_a_path_limits_the_ruby_files_and_skips_signatures
    Dir.chdir(File.join(Fixtures::DIR, "gaps")) do
      _, out, = run_cli("--only", "GetterSetterMismatch,PreferFind", "lib/shop.rb")
      assert_equal ["lib/shop.rb:54:5: PreferFind"], out.lines.map { _1.split(": ").first(2).join(": ") }
    end
  end

  def test_directories_select_only_checked_descendants_without_duplicates
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "Steepfile"), <<~RUBY)
        target :app do
          check "lib", "lib_extra"
          ignore "lib/ignored.rb"
          signature "sig"
        end
      RUBY
      Dir.mkdir(File.join(dir, "sig"))
      %w[lib/sub/item lib/ignored lib_extra/other].each do |stem|
        name = File.basename(stem).capitalize
        FileUtils.mkdir_p(File.join(dir, File.dirname(stem)))
        File.write(File.join(dir, "#{stem}.rb"), "class #{name}\n  def ready? = 'yes'\nend\n")
        File.write(File.join(dir, "sig", "#{name}.rbs"), "class #{name}\n  def ready?: () -> String\nend\n")
      end
      args = ["--root", dir, "--only", "PredicateReturnType"]
      status, out, = run_cli(*args, "lib")
      assert_equal 1, status
      assert_equal ["lib/sub/item.rb"], out.lines.map { _1.split(":").first }
      _, mixed, = run_cli(*args, "lib/", "lib/sub/item.rb", File.join(dir, "lib_extra"))
      assert_equal %w[lib/sub/item.rb lib_extra/other.rb], mixed.lines.map { _1.split(":").first }
    end
  end

  def test_the_project_directory_still_skips_signature_findings
    status, out, = run_cli("--root", File.join(Fixtures::DIR, "gaps"), "--only", "GetterSetterMismatch,PreferFind", ".")
    assert_equal 1, status
    assert_equal ["lib/shop.rb:54:5: PreferFind"], out.lines.map { _1.split(": ").first(2).join(": ") }
  end

  def test_an_unknown_rule_exits_2
    status, out, err = run_cli("--only", "Nope")
    assert_equal 2, status
    assert_equal "", out
    assert_match(/\Atypegap: unknown rule: Nope/, err)
  end

  def test_no_steepfile_exits_2
    Dir.mktmpdir do |dir|
      status, _, err = run_cli("--root", dir)
      assert_equal 2, status
      assert_match "no Steepfile", err
    end
  end

  def test_rules_lists_every_rule
    status, out, = run_cli("--rules")
    assert_equal 0, status
    assert_equal Typegap::Rules::NAMES, out.lines.map { _1[/\A\w+/] }
    assert_includes out, "UntypedCall (off by default): follows no-unsafe-call, no-unsafe-member-access\n"
  end
end
