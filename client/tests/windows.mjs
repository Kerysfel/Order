import { _electron as electron } from 'playwright'
import { expect } from '@playwright/test'
import path from 'node:path'

const executablePath = path.join(process.env.LOCALAPPDATA, 'Programs', 'Poryadok', 'Poryadok.exe')
for (const first of [true, false]) {
  const app = await electron.launch({ executablePath, timeout: 60000 })
  try {
    const page = await app.firstWindow()
    await page.setViewportSize({ width: 1080, height: 760 })
    await expect(page.getByText('Сегодня', { exact: true }).last()).toBeVisible()
    if (first) {
      await page.screenshot({ path: 'dist/windows.png' })
      const input = page.getByPlaceholder('Быстро добавить задачу')
      for (const name of ['Купить продукты', 'Оплатить счета']) {
        await input.fill(name)
        await input.press('Enter')
        await expect(page.getByText(name)).toBeVisible()
      }
      await page.getByRole('button', { name: 'Завершить: Купить продукты' }).click()
    }
    await expect(page.getByText('Выполнено 1 из 2')).toBeVisible()
    if (!first) {
      await page.screenshot({ path: 'dist/windows-tasks.png' })
      await page.getByText('Оплатить счета', { exact: true }).dblclick()
      await page.getByLabel('Описание').fill('Дом')
      await page.getByRole('button', { name: 'Сохранить', exact: true }).click()
      await page.getByRole('searchbox').fill('дом')
      await expect(page.getByText('Оплатить счета', { exact: true })).toBeVisible()
      await page.getByRole('button', { name: 'Календарь', exact: true }).click()
      await expect(page.locator('.grid')).toBeVisible()
      await page.screenshot({ path: 'dist/windows-calendar.png' })
    }
  } finally {
    await app.close()
  }
}
