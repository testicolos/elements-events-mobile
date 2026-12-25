// Isolated WebKit content script for Elements customer pages. Native language
// selection also applies on older servers and after forms redirect.
if (location.origin !== 'https://elements.com.qa' || !location.pathname.startsWith('/events/')) return;
const main = document.querySelector('main.ee-main');
if (!main) return;
const deletion = location.pathname.replace(/\/$/, '') === '/events/api/mobile/v1/account-deletion';
if (deletion) {
    const form = main.querySelector('form.ee-form input[name="step"]')?.form;
    if (form && !/wallet|المحفظة|محفظتك/i.test(main.textContent)) {
        const walletNote = document.createElement('p');
        walletNote.textContent = arabic
            ? 'إذا كان لديك رصيد في محفظتك، فسيراجع فريقنا طلب الحذف أولًا.'
            : 'If you have wallet credit, our team will review your deletion request first.';
        form.before(walletNote);
    }
    // The live form supplies the localized warning, confirmation and outcome.
    // Preserve its language on POST and resend without rewriting what the server decided.
    for (const node of main.querySelectorAll('form[action],a[href]')) {
        const key = node.tagName === 'FORM' ? 'action' : 'href';
        const target = new URL(node[key], location.href);
        if (target.origin === location.origin && target.pathname === location.pathname) {
            target.searchParams.set('lang', arabic ? 'ar' : 'en');
            node[key] = target.href;
        }
    }
}
// Restore both attributes on the English leg as well. Native navigation
// requests the corresponding copy from the site using its lang parameter.
document.documentElement.lang = arabic ? 'ar' : 'en';
document.documentElement.dir = arabic ? 'rtl' : 'ltr';
if (!arabic) return;
const copy = new Map([
    ['Delete account', 'حذف الحساب'],
    ['Account email', 'البريد الإلكتروني للحساب'],
    ['Send verification code', 'إرسال رمز التحقق'],
    ['Verification code', 'رمز التحقق'],
    ['Permanently delete my account', 'حذف حسابي نهائيًا'],
    ['I understand that deleting my account is permanent and cannot be undone.', 'أفهم أن حذف حسابي نهائي ولا يمكن التراجع عنه.'],
    ['Confirm permanent deletion to continue.', 'أكّد الحذف النهائي للمتابعة.'],
    ['Request a new code', 'طلب رمز جديد'],
    ['For help with an account deletion request, contact', 'للمساعدة في طلب حذف الحساب، تواصل معنا عبر'],
    ['Refresh this page before submitting again.', 'حدّث الصفحة قبل إعادة الإرسال.'],
    ['Enter a valid email address.', 'أدخل عنوان بريد إلكتروني صالحًا.'],
    ['That code is invalid or expired. Request a new code if needed.', 'رمز التحقق غير صحيح أو انتهت صلاحيته. يمكنك طلب رمز جديد.'],
    ['Book events and keep your tickets in one place.', 'احجز الفعاليات واحتفظ بتذاكرك في مكان واحد.'],
    ['Use at least 8 characters, including an uppercase letter, a lowercase letter, a number, and a symbol.', 'استخدم ٨ أحرف على الأقل، تشمل حرفًا كبيرًا وحرفًا صغيرًا ورقمًا ورمزًا.'],
    ['Country code', 'رمز البلد'], ['Contact number', 'رقم التواصل'], ['Mobile number', 'رقم الجوال'],
    ['No matching countries.', 'لا توجد بلدان مطابقة.'], ['Search country or code', 'ابحث عن بلد أو رمز اتصال'],
    ['Search countries or calling codes', 'ابحث عن بلد أو رمز اتصال'],
    ['Choose a photo', 'اختر صورة'], ['JPEG أو PNG أو WebP بحجم يصل إلى ٢ ميغابايت.', 'صورة بصيغة جاي بي إي جي أو بي إن جي أو ويب بي، بحجم يصل إلى ٢ ميغابايت.'],
    ['(optional)', '(اختياري)'], ['@username', '@اسم_المستخدم'], ['Sign up with Google','إنشاء حساب باستخدام جوجل']
]);
const regions = typeof Intl.DisplayNames === 'function' ? new Intl.DisplayNames('ar', {type:'region'}) : null;
const names = new Map([
    ['Tale Of Us','تيل أوف أس'],['Afterlife','أفترلايف'],['Tomorrowland','تومورولاند'],
    ['Ultra Music Festival','مهرجان ألترا الموسيقي'],['Awakenings','أويكنينغز'],['Zamna','زامنا'],
    ['Mixmag','ميكس ماغ'],['Resident Advisor','ريزيدنت أدفايزر'],['Endless','إندلس'],
    ['Deutsche Grammophon','دويتشه غراموفون'],['We Don’t Follow','وي دونت فولو'],['Amnesia','أمنيزيا']
]);
function localize(text, parent) {
    const clean = text.trim();
    if (!/[A-Za-z]/.test(clean)) return text;
    if (copy.has(clean)) return text.replace(clean, copy.get(clean));
    if (parent.closest('#ee-profile-wallet,.ee-split,.ee-wallet-picker')) {
        text = text.replace(/\bSkipCash\b/g,'سكيب كاش');
    }
    if (parent.closest('#event-description-text')) {
        for (const [term, ar] of names) text = text.replaceAll(term,ar);
    }
    if (parent.closest('.ee-ticket-option,.ee-cart,.ee-event-detail__booking,dialog,.ee-order,.ee-pass,.ee-wallet')) {
        text = text.replace(/\bVVIP\b/g,'نخبة كبار الشخصيات').replace(/\bVIP\b/g,'كبار الشخصيات')
            .replace(/(المنطقة|الفئة)\s+A\b/g,'$1 أ').replace(/(المنطقة|الفئة)\s+B\b/g,'$1 ب')
            .replace('مثل QA | 123456','مثل رمز قطر متبوعًا بالفاصل العمودي ورقم اللوحة');
    }
    return text.replace('خرائط Google','خرائط جوجل').replace(/^Country code, /,'رمز البلد، ');
}
function translateNode(node) {
    const el = node.parentElement;
    if (!el || el.closest('script,style,textarea,code,[contenteditable],.ee-ticket-reference')) return;
    const translated = localize(node.data,el);
    if (node.data !== translated) node.data = translated;
}
function label(el) {
    for (const key of ['title','aria-label','placeholder','alt']) {
        const value = el.getAttribute(key);
        if (!value) continue;
        const translated = localize(value,el);
        if (value !== translated) el.setAttribute(key,translated);
    }
}
function apply(root) {
    if (root.nodeType === Node.TEXT_NODE) { translateNode(root); return; }
    if (root.nodeType !== Node.ELEMENT_NODE) return;
    label(root);
    for (const el of root.querySelectorAll('[aria-label],[placeholder],[title],[alt]')) label(el);
    const walker = document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) translateNode(walker.currentNode);
}
for (const option of main.querySelectorAll('#phone-country option,[data-phone-country-select] option')) {
    if (!/^[A-Z]{2}$/.test(option.value)) continue;
    const code = option.text.match(/\+\d+/)?.[0];
    if (!code) continue;
    const country = regions?.of(option.value);
    if (!country) continue;
    option.text = country + ' \u200e' + code + '\u200e';
    option.setAttribute('aria-label',option.text);
    if (option.selected) {
        const field = option.closest('[data-phone-country]');
        const display = field?.querySelector('[data-phone-country-label]');
        if (display) display.textContent = option.text;
        field?.querySelector('[data-phone-country-toggle]')?.setAttribute('aria-label','رمز البلد، ' + option.text);
    }
}
// The OS file-picker label follows the device language, independently of this app's toggle.
for (const file of main.querySelectorAll('input[type=file]')) {
    const parent = file.closest('label');
    if (!parent || getComputedStyle(file).position === 'absolute') continue;
    const wrap = document.createElement('span');
    const status = document.createElement('span');
    wrap.style.cssText = 'display:block;position:relative;padding:.7rem;border:1px solid #645458;border-radius:.4rem;overflow-wrap:anywhere';
    file.before(wrap);
    wrap.append(file,status);
    file.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer';
    status.setAttribute('aria-live','polite');
    const update = () => { status.textContent = file.files[0]?.name || 'لم تُحدَّد صورة'; };
    file.addEventListener('change',update);
    file.addEventListener('focus',()=>{wrap.style.outline='2px solid #ff6969';});
    file.addEventListener('blur',()=>{wrap.style.outline='';});
    update();
}
// Show native constraint failures in the selected language without changing form validity.
const errors = new WeakMap();
function clear(input) {
    const message = errors.get(input);
    if (message) { message.remove(); errors.delete(input); }
}
main.addEventListener('invalid',event=>{
    const field=event.target;
    if (event.defaultPrevented || !field.validity || field.validity.valid) return;
    event.preventDefault();
    clear(field);
    const note = document.createElement('small');
    note.setAttribute('role','alert');
    note.style.cssText='color:#ff9095;display:block;font-size:.875rem;line-height:1.4;margin:.3rem 0';
    note.textContent = field.validity.valueMissing
        ? (field.tagName==='SELECT' ? 'يرجى اختيار قيمة.' : 'يرجى تعبئة هذا الحقل.')
        : (field.type==='email' ? 'أدخل عنوان بريد إلكتروني صالحًا.' : 'تحقّق من القيمة المدخلة.');
    field.after(note);
    errors.set(field,note);
    if (field === field.form?.querySelector(':invalid')) field.focus();
},true);
for(const type of ['input','change']) main.addEventListener(type, e=>clear(e.target),true);
apply(main);
new MutationObserver(records=>{
    for(const record of records) {
        if (record.type === 'attributes') label(record.target);
        else if (record.type === 'characterData') translateNode(record.target);
        else for (const node of record.addedNodes) apply(node);
    }
}).observe(main,{subtree:true,childList:true,characterData:true,attributeFilter:['aria-label','placeholder','title','alt']});
