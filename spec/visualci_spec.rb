# frozen_string_literal: true

# Saves a screenshot of every page of the docs site in light and dark mode,
# and of a few pages at phone width, for VisualCI to compare with the
# approved ones. Run it on its own:
#   bundle exec rspec spec/visualci_spec.rb

require 'spec_helper'
require 'fileutils'

# Chrome 158 rejects the `origin: '*'` that Capybara 3.40 passes to
# Storage.clearDataForOrigin when it resets the session after each example
# ("invalid argument: * is not a valid URL"). Each example here visits a page
# and only reads it, so skip that last clearing step when Chrome refuses it.
module VisualciSkipStorageClear
  def reset!
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => e
    raise unless e.message.include?('is not a valid URL')
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(VisualciSkipStorageClear)

VISUALCI_OUT = File.expand_path(ENV.fetch('VISUALCI_OUT', 'visualci-out'), Dir.pwd)

build_jekyll_site!
visualci_pages = load_sitemap

# Pages also taken at phone width (light mode), where the sidebar collapses.
VISUALCI_PHONE_PAGES = %w[
  /
  /docs/configuration/
  /docs/customization/
  /docs/navigation/
  /docs/search/
  /docs/ui-components/callouts/
  /docs/ui-components/code/
  /docs/ui-components/tables/
].freeze

# Sets the page's viewport to exactly this size (a window's size includes
# space the page doesn't get).
def visualci_viewport(width, height)
  page.driver.browser.execute_cdp(
    'Emulation.setDeviceMetricsOverride',
    width:, height:, deviceScaleFactor: 1, mobile: false
  )
end

def visualci_name(path)
  name = path.delete_prefix('/').delete_suffix('/').delete_suffix('.html')
  name = 'index' if name.empty?
  name.tr('/', '-')
end

describe 'Screenshots for VisualCI', :js, type: :feature do
  before(:all) { FileUtils.mkdir_p(VISUALCI_OUT) }

  shots = visualci_pages.flat_map { |path| [[path, 'light', 1280], [path, 'dark', 1280]] }
  shots += VISUALCI_PHONE_PAGES.map { |path| [path, 'light', 390] }

  shots.each do |path, theme, width|
    suffix = width == 1280 ? theme : "phone-#{theme}"
    it "#{path} in #{theme} mode, #{width} px wide" do
      # The viewport keeps the last page's size, and scrollHeight is never
      # less than the viewport: start each page from the same small one.
      visualci_viewport(width, 800)
      visit(path)
      page.execute_script("jtd.setTheme('#{theme}')")
      # setTheme swaps the stylesheet's href: wait until the new one is in.
      page.evaluate_async_script(<<~JS, theme)
        const [theme, done] = arguments;
        const link = document.querySelector('[rel="stylesheet"]');
        const timer = setInterval(() => {
          if (link.sheet && link.sheet.href.endsWith(`-${theme}.css`) && link.sheet.cssRules.length > 0) {
            clearInterval(timer);
            done();
          }
        }, 50);
      JS
      # Same pixels on every run: no caret, no transitions, no scrollbar (it
      # comes and goes with the page's height), fonts loaded.
      page.execute_script(<<~JS)
        const style = document.createElement('style');
        style.textContent = '*, *::before, *::after { transition: none !important; animation: none !important; caret-color: transparent !important; } html { scrollbar-width: none; }';
        document.head.appendChild(style);
      JS
      page.evaluate_async_script('document.fonts.ready.then(arguments[0])')
      height = page.evaluate_script('document.documentElement.scrollHeight')
      visualci_viewport(width, [height, 800].max)
      page.save_screenshot(File.join(VISUALCI_OUT, "#{visualci_name(path)}-#{suffix}.png"))
    end
  end
end
