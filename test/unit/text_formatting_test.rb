# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class RedmineMcpTextFormattingTest < ActiveSupport::TestCase
  fixtures :projects, :enabled_modules

  TF = RedmineMcp::TextFormatting

  # Stands in for a project patched by redmine_per_project_formatting.
  PerProject = Struct.new(:format, :modules) do
    def text_formatting_for(module_name)
      format if modules.empty? || modules.include?(module_name.to_s)
    end
  end

  def teardown
    Setting.clear_cache
  end

  def test_site_setting_applies_without_a_per_project_choice
    with_settings text_formatting: 'common_mark' do
      assert_equal 'common_mark', TF.for(Object.new, TF::ISSUES)
      assert_equal 'common_mark', TF.for(PerProject.new(nil, []), TF::WIKI)
      assert_equal 'common_mark', TF.for(PerProject.new('', []), TF::WIKI)
    end
  end

  def test_project_wide_choice_applies_to_every_module
    with_settings text_formatting: 'textile' do
      project = PerProject.new('common_mark', [])

      assert_equal 'common_mark', TF.for(project, TF::ISSUES)
      assert_equal 'common_mark', TF.for(project, TF::WIKI)
    end
  end

  def test_per_module_choice_applies_to_the_selected_modules_only
    with_settings text_formatting: 'textile' do
      project = PerProject.new('common_mark', %w[wiki])

      assert_equal 'textile', TF.for(project, TF::ISSUES)
      assert_equal 'common_mark', TF.for(project, TF::WIKI)
    end
  end

  def test_a_real_project_with_the_per_project_plugin
    skip 'redmine_per_project_formatting is not installed' unless Project.method_defined?(:text_formatting_for)

    with_settings text_formatting: 'textile' do
      project = Project.find(1)
      assert_equal 'textile', TF.for(project, TF::ISSUES)

      project.update_columns(text_formatting: 'common_mark', modules_for_formatting: nil)
      assert_equal 'common_mark', TF.for(project.reload, TF::ISSUES)
      assert_equal 'common_mark', TF.for(project, TF::WIKI)

      project.modules_for_formatting = %w[wiki]
      project.save!(validate: false)
      assert_equal 'textile', TF.for(project.reload, TF::ISSUES)
      assert_equal 'common_mark', TF.for(project, TF::WIKI)
    end
  end

  def test_instructions_name_the_site_format_and_warn_about_markdown_only_for_textile
    with_settings text_formatting: 'textile' do
      assert_includes TF.instructions, 'Textile (textile)'
      assert_includes TF.instructions, 'Markdown is not rendered'
    end
    with_settings text_formatting: 'common_mark' do
      assert_includes TF.instructions, 'CommonMark Markdown (common_mark)'
      assert_not_includes TF.instructions, 'not rendered'
    end
  end
end
