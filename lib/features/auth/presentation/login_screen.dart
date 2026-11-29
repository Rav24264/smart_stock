import '../../../core/widgets/stock_app_bar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/async_panel.dart';
import '../../../core/widgets/stock_widgets.dart';
import '../../../core/theme/stock_theme.dart';
import '../domain/auth_repository.dart';
import '../domain/registration.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController(),
      storeName = TextEditingController(),
      confirmation = TextEditingController();
  bool registering = false, submitted = false;
  bool obscure = true;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    name.dispose();
    storeName.dispose();
    confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = ref.watch(actionProvider).isLoading;
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final introInk = dark ? Colors.white : StockColors.ink;
    final introMuted = dark ? const Color(0xffc4d9d6) : const Color(0xff5b7079);
    final formCard = SurfaceCard(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (submitted) ...[
              const SizedBox(height: 12),
              const Center(
                child: IconTile(
                  Icons.hourglass_top_rounded,
                  size: 76,
                  color: StockColors.amber,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'بانتظار الموافقة',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 10),
              const Text(
                'تم إرسال طلب تسجيل متجرك. بعد موافقة مالك النظام تستطيع الدخول بالبريد وكلمة المرور اللذين اخترتهما.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 26),
              FilledButton(
                onPressed: () => setState(() {
                  submitted = false;
                  registering = false;
                }),
                child: const Text('العودة لتسجيل الدخول'),
              ),
            ] else ...[
              Text(
                registering ? 'ابدأ حكاية متجرك' : 'مرحبًا بعودتك',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                registering
                    ? 'أنشئ حسابك، وسنرسل طلبك للموافقة.'
                    : 'سجّل دخولك وتابع أعمالك من مكان واحد.',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 26),
              if (registering) ...[
                TextFormField(
                  controller: name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'اسم مالك المتجر',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                  validator: (v) =>
                      (v?.trim().length ?? 0) >= 2 ? null : 'أدخل اسمك',
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: storeName,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'اسم السوبرماركت',
                    prefixIcon: Icon(Icons.storefront_outlined),
                  ),
                  validator: (v) =>
                      (v?.trim().length ?? 0) >= 2 ? null : 'أدخل اسم المتجر',
                ),
                const SizedBox(height: 16),
              ],
              TextFormField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'البريد الإلكتروني',
                  hintText: 'name@example.com',
                  prefixIcon: Icon(Icons.alternate_email_rounded),
                ),
                validator: (v) =>
                    v != null && v.contains('@') ? null : 'أدخل بريدًا صحيحًا',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: password,
                obscureText: obscure,
                textDirection: TextDirection.ltr,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: [
                  registering
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ],
                textInputAction: registering
                    ? TextInputAction.next
                    : TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'كلمة المرور',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: obscure
                        ? 'إظهار كلمة المرور'
                        : 'إخفاء كلمة المرور',
                    onPressed: () => setState(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                validator: (v) => registering
                    ? (v == null || v.length < 12 || v.length > 128
                          ? 'استخدم من 12 إلى 128 حرفًا'
                          : null)
                    : v == null || v.isEmpty
                    ? 'أدخل كلمة المرور'
                    : null,
                onFieldSubmitted: (_) => busy ? null : _submit(),
              ),
              if (registering) ...[
                const SizedBox(height: 16),
                TextFormField(
                  controller: confirmation,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'تأكيد كلمة المرور',
                    prefixIcon: Icon(Icons.verified_user_outlined),
                  ),
                  validator: (v) =>
                      v == password.text ? null : 'الكلمتان غير متطابقتين',
                ),
              ] else
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () async {
                            if (!email.text.contains('@')) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('أدخل بريدك أولًا'),
                                ),
                              );
                              return;
                            }
                            await runAction(
                              context,
                              ref,
                              () => ref
                                  .read(authRepositoryProvider)
                                  .recover(email.text.trim()),
                              success: 'إذا كان البريد مسجلًا ستصلك رسالة لاستعادة الحساب',
                            );
                          },
                    child: const Text('نسيت كلمة المرور'),
                  ),
                ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: busy ? null : _submit,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (busy)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    if (busy) const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        busy
                            ? 'جارٍ الإرسال…'
                            : registering
                            ? 'إرسال طلب التسجيل'
                            : 'تسجيل الدخول',
                      ),
                    ),
                    if (!busy) ...[
                      const SizedBox(width: 12),
                      const Icon(Icons.arrow_back_rounded, size: 19),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(child: Divider(color: colors.outlineVariant)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      registering
                          ? 'لديك حساب بالفعل؟'
                          : 'جديد في Smart Stock؟',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Expanded(child: Divider(color: colors.outlineVariant)),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        registering = !registering;
                        form.currentState?.reset();
                      }),
                child: Text(
                  registering ? 'لدي حساب، تسجيل الدخول' : 'تسجيل متجر جديد',
                ),
              ),
              if (registering) ...[
                const SizedBox(height: 16),
                const InfoBanner(
                  'حساب المتجر يُفعّل بعد موافقة مالك النظام. حسابات الموظفين ينشئها مالك المتجر.',
                ),
              ],
            ],
          ],
        ),
      ),
    );
    final intro = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            BrandMark(size: 44, light: dark),
            SizedBox(width: 13),
            Text(
              'Smart Stock',
              style: TextStyle(
                color: introInk,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 26),
        Text(
          'متجرك. تحت السيطرة.',
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(color: introInk),
        ),
        const SizedBox(height: 8),
        Text(
          'مخزونك ومبيعاتك وفريقك،\nكل التفاصيل بين يديك.',
          style: TextStyle(color: introMuted, fontSize: 14, height: 1.8),
        ),
        const SizedBox(height: 24),
      ],
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: dark ? StockColors.ink : const Color(0xffeff6f3),
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: dark
                  ? const [StockColors.ink, Color(0xff183c43)]
                  : const [Color(0xffeff6f3), Color(0xfff7f9fc)],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1020),
                    child: Column(
                      children: [
                        if (constraints.maxWidth >= 800)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: intro),
                              const SizedBox(width: 56),
                              Expanded(child: formCard),
                            ],
                          )
                        else
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 460),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [intro, formCard],
                            ),
                          ),
                        const SizedBox(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              color: introMuted,
                              size: 16,
                            ),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'مساحة عمل آمنة لمتجرك',
                                style: TextStyle(
                                  color: introMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (form.currentState!.validate()) {
      if (registering) {
        final ok = await runAction(
          context,
          ref,
          () => ref
              .read(authRepositoryProvider)
              .registerStore(
                OwnerRegistration(
                  name: name.text,
                  storeName: storeName.text,
                  email: email.text,
                  password: password.text,
                ),
              ),
        );
        if (ok && mounted) {
          password.clear();
          confirmation.clear();
          setState(() => submitted = true);
        }
        return;
      }
      await runAction(
        context,
        ref,
        () =>
            Login(ref.read(authRepositoryProvider))(email.text, password.text),
      );
    }
  }
}

class PasswordScreen extends ConsumerStatefulWidget {
  const PasswordScreen({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  ConsumerState<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends ConsumerState<PasswordScreen> {
  final password = TextEditingController(), confirm = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: StockAppBar(
      title: 'تعيين كلمة المرور',
      onBack: Navigator.canPop(context) ? () => Navigator.pop(context) : null,
    ),
    body: PageBody(
      children: [
        const HeroPanel(
          eyebrow: 'أمان الحساب',
          title: 'كلمة مرور جديدة',
          subtitle: 'اختر كلمة مرور قوية تحافظ على حسابك.',
          icon: Icons.lock_outline_rounded,
        ),
        const SizedBox(height: 20),
        Form(
          key: form,
          child: Column(
            children: [
              TextFormField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'كلمة المرور الجديدة',
                ),
                validator: (v) =>
                    (v?.length ?? 0) >= 12 ? null : 'استخدم 12 حرفًا على الأقل',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: confirm,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'تأكيد كلمة المرور',
                ),
                validator: (v) =>
                    v == password.text ? null : 'الكلمتان غير متطابقتين',
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: ref.watch(actionProvider).isLoading
                    ? null
                    : () async {
                        if (!form.currentState!.validate()) return;
                        final ok = await runAction(
                          context,
                          ref,
                          () => ref
                              .read(authRepositoryProvider)
                              .setPassword(password.text),
                          success: 'تم حفظ كلمة المرور',
                        );
                        if (ok) widget.onDone();
                      },
                child: const Text('حفظ كلمة المرور'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
