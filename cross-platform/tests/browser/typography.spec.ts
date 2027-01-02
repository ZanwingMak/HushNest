import { test, expect } from '@playwright/test';
import type { Page } from '@playwright/test';

/** 检查自然换行后的正文和控件标签，防止窄屏或大字体造成文字裁切。 */
async function expectReadableLayout(page: Page) {
  const problems = await page.evaluate(() => {
    const issues: string[] = [];
    if (document.documentElement.scrollWidth > innerWidth + 1) {
      issues.push('page overflows horizontally');
      for (const element of document.querySelectorAll<HTMLElement>('main *,.nav-item')) {
        if (element.getBoundingClientRect().right > innerWidth + 1) issues.push(`overflows: ${element.className} ${element.textContent?.trim().slice(0, 60)}`);
      }
    }
    const elements = document.querySelectorAll<HTMLElement>('h1,h2,h3,p,.nav-item span,.sound-tile span,.primary-button,.select-field>span');
    for (const element of elements) {
      if (!element.getClientRects().length) continue;
      if (element.scrollWidth > element.clientWidth + 2 || element.scrollHeight > element.clientHeight + 2) {
        issues.push(`clipped: ${element.textContent?.trim()}`);
      }
      if (element.tagName === 'P' && parseFloat(getComputedStyle(element).fontSize) < 12) {
        issues.push(`small body: ${element.textContent?.trim()}`);
      }
    }
    return issues;
  });
  expect(problems).toEqual([]);
}

for (const language of ['zh-Hans', 'zh-Hant', 'en', 'ja', 'ko', 'es']) {
  for (const largeText of [false, true]) {
    test(`${language} typography stays readable at mobile, tablet and desktop sizes${largeText ? ' with large text' : ''}`, async ({ page }, testInfo) => {
      test.setTimeout(60000);
      await page.addInitScript(({ language, largeText }) => {
        localStorage.setItem('hushnest:preferences', JSON.stringify({ language, largeText, output: 'speaker', appearance: largeText ? 'dark' : 'light', duration: 43200 }));
        HTMLMediaElement.prototype.play = async function () {};
      }, { language, largeText });
      const localized = page.waitForResponse(response => response.url().endsWith(`/locales/${language}.json`) && response.ok());
      await page.goto('/');
      await localized;
      await expect(page.locator('html')).toHaveAttribute('lang', language);
      for (const width of [320, 768, 1280]) {
        await page.setViewportSize({ width, height: 900 });
        for (let index = 0; index < 4; index++) {
          await page.locator('.nav-item').nth(index).click();
          await expectReadableLayout(page);
          if (language === 'zh-Hans' && !largeText && index === 0 && width !== 768) {
            await page.screenshot({ path: testInfo.outputPath(`typography-${width}.png`), fullPage: true });
          }
        }
        await page.locator('.nav-item').first().click();
        await page.locator('.add-preset').click();
        await expect(page.getByRole('dialog')).toBeVisible();
        await expectReadableLayout(page);
        await page.keyboard.press('Escape');
      }
    });
  }
}
