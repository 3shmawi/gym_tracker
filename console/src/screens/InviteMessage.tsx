// The message to send, in Arabic or English, with a copy button.
import { useState } from 'preact/hooks';
import { inviteText, type Invitation } from '../core/invite.ts';
import type { Lang } from '../core/prefs.ts';
import { DICTIONARIES, useI18n } from '../i18n/index.ts';
import { Button } from '../ui/parts.tsx';

export function InviteMessage({ invitation }: { invitation: Invitation }) {
  const { t, lang } = useI18n();
  const [language, setLanguage] = useState<Lang>(lang);
  const [copied, setCopied] = useState<boolean | null>(null);
  const text = inviteText(DICTIONARIES[language], invitation);
  async function copy() {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
    } catch {
      setCopied(false);
    }
  }
  return (
    <>
      <div class="chips" role="group" aria-label={t.msgLang}>
        {(['ar', 'en'] as const).map((value) => (
          <button key={value} type="button" class="chip" lang={value} aria-pressed={language === value} data-testid={`message-${value}`} onClick={() => { setLanguage(value); setCopied(null); }}>
            {value === 'ar' ? t.msgArabic : t.msgEnglish}
          </button>
        ))}
      </div>
      <label class="field">
        <span class="visually-hidden">{t.msgLabel}</span>
        <textarea rows={11} readOnly lang={language} dir={language === 'ar' ? 'rtl' : 'ltr'} value={text} data-testid="invite-message" />
      </label>
      <div class="actions actions-start">
        <Button kind="primary" icon="copy" onClick={() => void copy()} testid="copy-message">
          {t.msgCopy}
        </Button>
      </div>
      <p class="notice" role="status" data-testid="message-copied">
        {copied === null ? '' : copied ? t.copied : t.msgCopyFailed}
      </p>
    </>
  );
}
