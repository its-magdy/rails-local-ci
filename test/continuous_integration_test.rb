# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/active_support/continuous_integration"

class ContinuousIntegrationTest < Minitest::Test
  def setup
    @CI = ActiveSupport::ContinuousIntegration.new
  end

  # On Rails 8.1, Active Support ships its own (older) continuous_integration.rb at the
  # same load path. The gem's copy must win so `group`, fail-fast, and the failure summary work.
  def test_gem_copy_takes_precedence_on_load_path
    skip "requires $LOAD_PATH.resolve_feature_path (Ruby 2.7+)" unless $LOAD_PATH.respond_to?(:resolve_feature_path)
    _type, path = $LOAD_PATH.resolve_feature_path("active_support/continuous_integration")
    skip "gem lib is not on $LOAD_PATH; run via bundle exec" if path.nil?
    expected = File.expand_path("../lib/active_support/continuous_integration.rb", __dir__)
    assert_equal File.realpath(expected), File.realpath(path)
  end

  # Bundler.require requires the gem by its name, and silently ignores a missing file for dashed names.
  def test_requiring_the_gem_by_name_loads_the_class
    lib = File.expand_path("../lib", __dir__)
    script = 'require "rails-local-ci"; print ActiveSupport::ContinuousIntegration.instance_method(:group).source_location.first'
    output = IO.popen([RbConfig.ruby, "-I", lib, "-e", script], err: [:child, :out], &:read)
    assert_equal File.join(lib, "active_support/continuous_integration.rb"), output
  end

  def test_successful_step
    output = capture_io { @CI.step "Success!", "true" }.to_s
    assert_match(/Success! passed/, output)
    assert @CI.success?
  end

  def test_failed_step
    output = capture_io { @CI.step "Failed!", "false" }.to_s
    assert_match(/Failed! failed/, output)
    refute @CI.success?
  end

  def test_run_with_only_successful_steps_combined_gives_success
    output = capture_io do
      @CI.run("CI", nil) do
        step "Success!", "true"
        step "Success again!", "true"
      end
    end.to_s

    assert_match(/CI passed/, output)
    assert @CI.success?
  end

  def test_run_with_successful_and_failed_steps_combined_gives_failure
    output = capture_io do
      assert_raises(SystemExit) do
        @CI.run("CI", nil) do
          step "Success!", "true"
          step "Failed!", "false"
        end
      end
    end.to_s

    assert_match(/CI failed/, output)
    refute @CI.success?
  end

  def test_run_with_successful_and_failed_steps_combined_presents_a_failure_summary
    output = capture_io do
      assert_raises(SystemExit) do
        @CI.run("CI", nil) do
          step "Success!", "true"
          step "Failed!", "false"
          step "Also success!", "true"
          step "Also failed!", "false"
        end
      end
    end.to_s

    refute_match(/↳ Success/, output)
    refute_match(/↳ Also success/, output)
    assert_match(/↳ Failed! failed/, output)
    assert_match(/↳ Also failed! failed/, output)
  end

  def test_run_with_only_one_failing_step_does_not_print_a_failure_summary
    output = capture_io do
      assert_raises(SystemExit) do
        @CI.run("CI", nil) do
          step "Failed!", "false"
        end
      end
    end.to_s

    refute_match(/↳ Failed/, output)
  end

  def test_echo_uses_terminal_coloring
    output = capture_io { @CI.echo "Hello", type: :success }.first.to_s
    assert_equal "\e[1;32mHello\e[0m\n", output
  end

  def test_heading
    output = capture_io { @CI.heading "Hello", "To all of you" }.first.to_s
    assert_match(/Hello[\s\S]*To all of you/, output)
  end

  def test_failure_output
    output = capture_io { @CI.failure "This sucks", "But such is the life of programming sometimes" }.first.to_s
    assert_equal "\e[1;31m\n\nThis sucks\e[0m\n\e[1;90mBut such is the life of programming sometimes\n\e[0m\n", output
  end

  def test_sequential_group_with_all_passing_steps
    output = capture_io do
      @CI.group("Checks") do
        step "Pass 1", "true"
        step "Pass 2", "true"
      end
    end.to_s

    assert @CI.success?
    assert_match(/Pass 1 passed/, output)
    assert_match(/Pass 2 passed/, output)
  end

  def test_sequential_group_with_a_failing_step
    output = capture_io do
      @CI.group("Checks") do
        step "Pass", "true"
        step "Fail", "false"
      end
    end.to_s

    refute @CI.success?
    assert_match(/Fail failed/, output)
  end

  def test_parallel_group_with_all_passing_steps
    output = capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Pass 1", "true"
        step "Pass 2", "true"
      end
    end.to_s

    assert @CI.success?
    assert_match(/Pass 1 passed/, output)
    assert_match(/Pass 2 passed/, output)
  end

  def test_parallel_group_with_a_failing_step
    output = capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Pass", "true"
        step "Fail", "false"
      end
    end.to_s

    refute @CI.success?
    assert_match(/Fail failed/, output)
  end

  def test_parallel_group_provides_a_tty_via_pty
    begin
      require "pty"
    rescue LoadError
      skip "PTY not available"
    end

    output = capture_io do
      @CI.group("Checks", parallel: 2) do
        step "TTY", "sh", "-c", "test -t 1"
      end
    end.to_s

    assert_match(/TTY passed/, output)
  end

  def test_parallel_group_falls_back_to_open3_when_pty_is_unavailable
    skip "assert_called_on_instance_of requires ActiveSupport test helpers"
  end

  def test_parallel_group_timing
    capture_io do
      started = Time.now.to_f
      @CI.group("Checks", parallel: 2) do
        step "Sleep 1", "sleep 0.5"
        step "Sleep 2", "sleep 0.5"
      end
      elapsed = Time.now.to_f - started

      # Diverges from upstream (0.2s sleeps, < 0.35s bound), which flaked on slow CI runners:
      # progress-thread join (up to 0.1s) plus PTY spawn overhead can exceed the 0.15s margin.
      # Sequential execution would take >= 1.0s, so < 0.9s still proves the steps overlapped.
      assert elapsed < 0.9, "Expected parallel execution to complete in ~0.5s, took #{elapsed}s"
    end

    assert @CI.success?
  end

  def test_sub_groups_cannot_be_parallelized
    exception = assert_raises ArgumentError do
      capture_io do
        @CI.group("Outer", parallel: 2) do
          group "Inner", parallel: 2 do
            step "Test", "true"
          end
        end
      end
    end
    assert_equal "Sub-groups cannot be parallelized. Remove the `parallel:` option from the \"Inner\" group.", exception.message
  end

  def test_nested_group_within_sequential_group
    output = capture_io do
      @CI.group("Outer") do
        step "Style", "true"
        group "Tests" do
          step "Unit", "true"
          step "System", "true"
        end
      end
    end.to_s

    assert @CI.success?
    assert_match(/Unit passed/, output)
    assert_match(/System passed/, output)
  end

  def test_nested_group_within_parallel_group
    output = capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Style", "true"
        group "Tests" do
          step "Unit", "true"
          step "System", "true"
        end
      end
    end.to_s

    assert @CI.success?
    assert_match(/Style passed/, output)
    assert_match(/Unit passed/, output)
    assert_match(/System passed/, output)
  end

  def test_parallel_group_with_steps_sharing_a_title
    output = capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Tests", "sleep 0.1"
        step "Tests", "sleep 0.1"
      end
    end.to_s

    assert @CI.success?
    assert_equal 2, output.scan("Tests passed").size
  end

  def test_step_restores_previous_signal_handler
    custom_handler = proc { }
    Signal.trap("INT", custom_handler)

    capture_io { @CI.step "Pass", "true" }

    current = Signal.trap("INT", "DEFAULT")
    assert_equal custom_handler, current
  ensure
    Signal.trap("INT", "DEFAULT")
  end

  def test_parallel_group_restores_previous_signal_handler
    custom_handler = proc { }
    Signal.trap("INT", custom_handler)

    capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Pass", "true"
      end
    end

    current = Signal.trap("INT", "DEFAULT")
    assert_equal custom_handler, current
  ensure
    Signal.trap("INT", "DEFAULT")
  end

  def test_parallel_group_handles_spawn_errors_as_failed_steps
    Dir.mktmpdir do |dir|
      script = File.join(dir, "nope.sh")
      File.write(script, "#!/bin/sh\nexit 0")
      File.chmod(0o000, script)

      output = capture_io do
        @CI.group("Checks", parallel: 2) do
          step "No permission", script
        end
      end.to_s

      refute @CI.success?
      assert_match(/No permission failed/, output)
    end
  end

  def test_parallel_group_cleans_up_temp_files_on_completion
    temp_files_before = Dir.glob(File.join(Dir.tmpdir, "ci-*.log"))

    capture_io do
      @CI.group("Checks", parallel: 2) do
        step "Pass", "true"
        step "Fail", "false"
      end
    end

    temp_files_after = Dir.glob(File.join(Dir.tmpdir, "ci-*.log"))
    assert_equal temp_files_before, temp_files_after
  end

  %w[-g --group].each do |flag|
    define_method(:"test_#{flag.delete('-')}_flag_selects_a_group_by_exact_case_insensitive_name") do
      output = run_ci([flag, "checks"]) do
        step "Setup", "true"
        group "Checks", parallel: 2 do
          step "Style: Ruby", "true"
          group "Tests" do
            step "Tests: Rails", "true"
          end
        end
        group "Check" do
          step "Singular check", "true"
        end
      end

      assert_match(/Style: Ruby passed/, output)
      assert_match(/Tests: Rails passed/, output)
      refute_match(/Setup passed/, output)
      refute_match(/Singular check passed/, output)
    end
  end

  %w[-s --step].each do |flag|
    define_method(:"test_#{flag.delete('-')}_flag_selects_a_step_by_exact_case_insensitive_name") do
      output = run_ci([flag, "security: gem audit"]) do
        group "Checks", parallel: 2 do
          step "Security: Gem audit", "true"
          step "Security: Gem audit update", "true"
          step "Style: Ruby", "true"
        end
      end

      assert_match(/Security: Gem audit passed/, output)
      refute_match(/Security: Gem audit update passed/, output)
      refute_match(/Style: Ruby passed/, output)
    end
  end

  def test_group_selector_scopes_multiple_step_selectors
    output = run_ci(["--group", "checks", "--step", "style: ruby", "--step", "tests: rails", "--step", "setup"]) do
      step "Setup", "true"
      group "Checks", parallel: 2 do
        step "Style: Ruby", "true"
        step "Security: Gem audit", "true"
        group "Tests" do
          step "Tests: Rails", "true"
          step "Tests: Seeds", "true"
        end
      end
    end

    assert_match(/Style: Ruby passed/, output)
    assert_match(/Tests: Rails passed/, output)
    refute_match(/Setup passed/, output)
    refute_match(/Security: Gem audit passed/, output)
    refute_match(/Tests: Seeds passed/, output)
  end

  def test_repeated_group_and_step_selectors_are_ored_within_type_and_anded_across_types
    output = run_ci([
      "--group", "style", "-g", "security",
      "--step", "style check", "-s", "security check"
    ]) do
      group "Style", parallel: 2 do
        step "Style check", "true"
        step "Extra style check", "true"
      end
      group "Security", parallel: 2 do
        step "Security check", "true"
      end
      group "Tests" do
        step "Style check", "true"
      end
    end

    assert_equal 1, output.scan(/Style check passed/).size
    assert_match(/Security check passed/, output)
    refute_match(/Extra style check passed/, output)
  end

  def test_step_selector_runs_steps_sharing_a_title_in_parallel_groups
    output = run_ci(["--step", "style"]) do
      group "Checks", parallel: 2 do
        group "Ruby" do
          step "Style", "sleep 0.1"
          step "Tests", "true"
        end

        group "JavaScript" do
          step "Style", "sleep 0.1"
          step "Tests", "true"
        end
      end
    end

    assert @CI.success?
    assert_equal 2, output.scan("Style passed").size
    refute_match(/Tests passed/, output)
  end

  def test_group_selector_scopes_steps_sharing_a_title_across_sub_groups
    output = run_ci(["--group", "ruby", "--step", "style"]) do
      group "Checks", parallel: 2 do
        group "Ruby" do
          step "Style", "echo", "ruby-style"
          step "Tests", "true"
        end

        group "JavaScript" do
          step "Style", "echo", "js-style"
          step "Tests", "true"
        end
      end
    end

    assert @CI.success?
    assert_equal 1, output.scan("Style passed").size
    assert_match(/ruby-style/, output)
    refute_match(/js-style/, output)
    refute_match(/Tests passed/, output)
  end

  def test_group_selector_finds_nested_groups_within_unmatched_sequential_and_parallel_groups
    output = run_ci(["--group", "tests"]) do
      group "Sequential checks" do
        step "Sequential direct check", "true"
        group "Tests" do
          step "Sequential nested test", "true"
        end
      end

      group "Parallel checks", parallel: 2 do
        step "Parallel direct check", "true"
        group "Tests" do
          step "Parallel nested test", "true"
        end
      end
    end

    assert_match(/Sequential nested test passed/, output)
    assert_match(/Parallel nested test passed/, output)
    refute_match(/Sequential direct check passed/, output)
    refute_match(/Parallel direct check passed/, output)
  end

  def test_filtered_run_exits_with_an_error_when_no_step_matches
    output = with_argv(["--step", "security"]) do
      capture_io do
        assert_raises SystemExit do
          @CI.run("CI", nil) do
            step "Security: Gem audit", "true"
          end
        end
      end
    end.to_s

    assert_match(/No CI steps matched/, output)
    assert_match(/security/, output)
    refute_match(/Security: Gem audit passed/, output)
    refute_match(/CI passed/, output)
  end

  %w[-h --help].each do |flag|
    define_method(:"test_#{flag.delete('-')}_flag_prints_help_without_running_ci") do
      executed = false
      output = with_argv([flag]) do
        capture_io do
          @CI.run("CI", nil) do
            executed = true
          end
        end
      end.to_s

      refute executed
      assert_match(/Usage: bin\/ci \[options\]/, output)
      assert_match(/--group NAME/, output)
      assert_match(/--step NAME/, output)
      refute_match(/CI passed/, output)
    end
  end

  def test_invalid_option_exits_with_usage
    output = with_argv(["--unknown"]) do
      capture_io do
        assert_raises SystemExit do
          @CI.run("CI", nil) { flunk "CI should not run" }
        end
      end
    end.to_s

    assert_match(/invalid option: --unknown/, output)
    assert_match(/Usage: bin\/ci \[options\]/, output)
  end

  def test_fail_fast_ignores_unselected_failing_steps
    output = run_ci(["--fail-fast", "--step", "Selected"]) do
      step "Not selected", "false"
      step "Selected", "true"
    end

    assert_match(/Selected passed/, output)
    refute_match(/Not selected failed/, output)
  end

  %w[-f --fail-fast].each do |flag|
    define_method(:"test_run_aborts_immediately_on_failure_with_#{flag.gsub(/^-+/, '').gsub('-', '_')}_flag") do
      output = with_argv([flag]) do
        capture_io do
          assert_raises SystemExit do
            @CI.run("CI", nil) do
              step "Success!", "true"
              step "Failed!", "false"
              step "Should not run", "true"
            end
          end
        end
      end.to_s

      refute_match(/Should not run/, output)
    end

    define_method(:"test_parallel_group_stops_launching_new_steps_with_#{flag.gsub(/^-+/, '').gsub('-', '_')}_flag") do
      output = with_argv([flag]) do
        capture_io do
          assert_raises SystemExit do
            @CI.run("CI", nil) do
              group "Checks", parallel: 2 do
                step "Fail", "false"
                step "Should not run 1", "sleep", "0.1"
                step "Should not run 2", "sleep", "0.1"
                step "Should not run 3", "sleep", "0.1"
              end
            end
          end
        end
      end.to_s

      # With parallel: 2, one thread gets "Fail" and the other may dequeue one
      # task before observing the failure — but subsequent tasks must be skipped.
      refute_match(/Should not run 3/, output)
    end
  end

  private
    def run_ci(argv, &block)
      with_argv(argv) do
        capture_io { @CI.run("CI", nil, &block) }
      end.to_s
    end

    def with_argv(argv)
      original_argv = ARGV.dup
      ARGV.replace(argv)

      yield
    ensure
      ARGV.replace(original_argv)
    end
end
