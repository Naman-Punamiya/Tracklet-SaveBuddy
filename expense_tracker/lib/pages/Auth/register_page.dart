import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:expense_tracker/constant.dart';
import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_dimensions.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/core/theme/app_shadows.dart';
import 'package:expense_tracker/core/theme/app_spacing.dart';
import 'package:expense_tracker/core/theme/app_text_theme.dart';
import 'package:expense_tracker/core/widgets/app_loading.dart';
import 'package:expense_tracker/custom_widgets/custom_textfield.dart';
import 'package:expense_tracker/pages/Auth/login_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class RegisterPage extends StatefulWidget {
  final http.Client? client;
  const RegisterPage({super.key, this.client});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final TextEditingController fullNameController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController = TextEditingController();
  final FocusNode _emailFocusNode = FocusNode();
  final FocusNode _passwordFocusNode = FocusNode();
  final FocusNode _confirmPasswordFocusNode = FocusNode();
  bool _isLoading = false;
  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _confirmPasswordError;

  @override
  void dispose() {
    fullNameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    _confirmPasswordFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    double deviceHeight = MediaQuery.of(context).size.height;
    double deviceWidth = MediaQuery.of(context).size.width;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightSurface,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned(
              left: -deviceWidth / 1.15,
              top: -deviceHeight / 10,
              child: Transform.rotate(
                angle: 3.14 / 3.5,
                child: Container(
                  height: deviceHeight / 2,
                  width: deviceWidth,
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.primaryAccent.withValues(alpha: 0.10)
                        : AppColors.primaryTint,
                    borderRadius: const BorderRadius.all(Radius.circular(40)),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: Padding(
                        padding: AppSpacing.p24,
                        child: AutofillGroup(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? AppColors.darkSurface
                                      : AppColors.lightSurface,
                                  borderRadius: AppRadius.dialog,
                                  boxShadow: isDark
                                      ? null
                                      : AppShadows.cardShadowList,
                                ),
                                child: Icon(
                                  Icons.account_balance_wallet_rounded,
                                  color: context.appPrimary,
                                  size: 56,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.small),
                              Text(
                                "Create Account",
                                style: AppTextTheme.displayLargeFor(context),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "Let's get you started",
                                style: AppTextTheme.bodyMediumFor(context),
                              ),
                              const SizedBox(height: AppSpacing.medium),
                              CustomTextfield(
                                textEditingController: fullNameController,
                                hintText: "Full Name",
                                icon: Icons.person_outline,
                                isPassword: false,
                                errorText: _nameError,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.name],
                                onChanged: (_) {
                                  if (_nameError != null) {
                                    setState(() => _nameError = null);
                                  }
                                },
                                onSubmitted: (_) =>
                                    _emailFocusNode.requestFocus(),
                              ),
                              const SizedBox(height: 12),
                              CustomTextfield(
                                textEditingController: emailController,
                                focusNode: _emailFocusNode,
                                hintText: "Email",
                                icon: Icons.email_outlined,
                                isPassword: false,
                                errorText: _emailError,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.email],
                                onChanged: (_) {
                                  if (_emailError != null) {
                                    setState(() => _emailError = null);
                                  }
                                },
                                onSubmitted: (_) =>
                                    _passwordFocusNode.requestFocus(),
                              ),
                              const SizedBox(height: 12),
                              CustomTextfield(
                                textEditingController: passwordController,
                                focusNode: _passwordFocusNode,
                                hintText: "Password",
                                icon: Icons.lock_outline,
                                isPassword: true,
                                errorText: _passwordError,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [
                                  AutofillHints.newPassword
                                ],
                                onChanged: (_) {
                                  if (_passwordError != null) {
                                    setState(() => _passwordError = null);
                                  }
                                },
                                onSubmitted: (_) =>
                                    _confirmPasswordFocusNode.requestFocus(),
                              ),
                              const SizedBox(height: 12),
                              CustomTextfield(
                                textEditingController: confirmPasswordController,
                                focusNode: _confirmPasswordFocusNode,
                                hintText: "Confirm Password",
                                icon: Icons.lock_outline,
                                isPassword: true,
                                errorText: _confirmPasswordError,
                                textInputAction: TextInputAction.done,
                                autofillHints: const [
                                  AutofillHints.newPassword
                                ],
                                onChanged: (_) {
                                  if (_confirmPasswordError != null) {
                                    setState(() => _confirmPasswordError = null);
                                  }
                                },
                                onSubmitted: (_) {
                                  if (!_isLoading) userAuthenticated();
                                },
                              ),
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  "Use at least 6 characters for your password.",
                                  style: AppTextTheme.bodySmallFor(context),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.medium),
                              SizedBox(
                                width: double.infinity,
                                height: AppDimensions.buttonHeight52,
                                child: ElevatedButton(
                                  onPressed:
                                      _isLoading ? null : userAuthenticated,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: context.appButtonBg,
                                    disabledBackgroundColor: context.appButtonBg
                                        .withValues(alpha: 0.6),
                                    foregroundColor: context.appOnPrimary,
                                    elevation: 2,
                                    shadowColor: AppColors.shadowPrimary,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: AppRadius.medium,
                                    ),
                                  ),
                                  child: _isLoading
                                      ? AppButtonLoading(
                                          color: context.appOnPrimary)
                                      : const Text(
                                          "Register",
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.large),
                              Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    "Already have an account? ",
                                    style: AppTextTheme.bodyMediumFor(context),
                                  ),
                                  InkWell(
                                    onTap: () {
                                      Navigator.of(context).pushReplacement(
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              const LoginPage(),
                                        ),
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                        horizontal: 6,
                                      ),
                                      child: Text(
                                        "Sign in",
                                        style: TextStyle(
                                          color: context.appPrimary,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                        ),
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
                );
              },
            ),
            if (Navigator.of(context).canPop())
              Positioned(
                top: 8,
                left: 8,
                child: IconButton(
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimary,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Back',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> userAuthenticated() async {
    final name = fullNameController.text.trim();
    final email = emailController.text.trim();
    final password = passwordController.text.trim();
    final confirmPassword = confirmPasswordController.text.trim();

    final emailRegex = RegExp(r"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$");
    String? nextNameErr;
    String? nextEmailErr;
    String? nextPassErr;
    String? nextConfirmErr;

    if (name.isEmpty) {
      nextNameErr = "Please enter your full name";
    }
    if (email.isEmpty) {
      nextEmailErr = "Please enter your email address";
    } else if (!emailRegex.hasMatch(email)) {
      nextEmailErr = "Please enter a valid email address (e.g. user@example.com)";
    }
    if (password.isEmpty) {
      nextPassErr = "Please enter a password";
    } else if (password.length < 6) {
      nextPassErr = "Password must be at least 6 characters long";
    }
    if (password != confirmPassword) {
      nextConfirmErr = "Passwords do not match";
    }

    if (nextNameErr != null ||
        nextEmailErr != null ||
        nextPassErr != null ||
        nextConfirmErr != null) {
      setState(() {
        _nameError = nextNameErr;
        _emailError = nextEmailErr;
        _passwordError = nextPassErr;
        _confirmPasswordError = nextConfirmErr;
      });
      return;
    }

    setState(() {
      _nameError = null;
      _emailError = null;
      _passwordError = null;
      _confirmPasswordError = null;
    });

    setState(() {
      _isLoading = true;
    });

    try {
      final client = widget.client;
      final Uri regUri = Uri.parse("${userUrl}register");
      final Map<String, String> headers = {
        "Content-Type": "application/json",
        "Accept": "application/json",
      };
      final String payload = jsonEncode({
        "name": name,
        "email": email,
        "password": password,
      });
      final response = client != null
          ? await client
              .post(regUri, headers: headers, body: payload)
              .timeout(const Duration(seconds: 15))
          : await http
              .post(regUri, headers: headers, body: payload)
              .timeout(const Duration(seconds: 15));

      if (!mounted) return;

      if (response.statusCode != 200 && response.statusCode != 201) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Registration failed! Please try again."),
            backgroundColor: AppColors.expense,
          ),
        );
        return;
      } else {
        final data = safeJsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final int fetchedUserId = (data['id'] as num?)?.toInt() ?? 0;
          SharedPreferences prefs = await SharedPreferences.getInstance();
          final String? previousEmail = prefs.getString("last_logged_in_email") ?? prefs.getString("email");
          final String normalizedPreviousEmail = (previousEmail ?? "").trim().toLowerCase();
          final String normalizedIncomingEmail = email.trim().toLowerCase();

          // Account-switch: owner_scope isolation preserves each user's local records
          // and pending_sync queue separately, as well as guest & legacy_unresolved data.
          if (normalizedPreviousEmail.isNotEmpty && normalizedPreviousEmail != normalizedIncomingEmail) {
            SyncEngine.resetInitialSync();
          }

          await AuthSessionService.instance.setAuthenticatedSession(
            userId: fetchedUserId,
            email: email,
            password: password,
            prefs: prefs,
          );

          if (!mounted) return;

          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Registration successful!"),
              backgroundColor: AppColors.income,
            ),
          );
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(
              builder: (context) => HomePage(
                userId: fetchedUserId,
                email: email,
                password: password,
              ),
            ),
            (route) => false,
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Server returned an invalid response. Please try again."),
              backgroundColor: AppColors.expense,
            ),
          );
        }
      }
    } on SocketException catch (e) {
      debugPrint("Register SocketException: $e");
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Server is unreachable. Please check your internet connection.",
          ),
          backgroundColor: AppColors.expense,
        ),
      );
    } on TimeoutException catch (e) {
      debugPrint("Register TimeoutException: $e");
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Connection timed out. Please try again later."),
          backgroundColor: AppColors.expense,
        ),
      );
    } on http.ClientException catch (e) {
      debugPrint("Register ClientException: $e");
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Client error. Please verify network settings."),
          backgroundColor: AppColors.expense,
        ),
      );
    } catch (e) {
      debugPrint("Register unexpected exception: $e");
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Unable to complete registration right now. Please try again."),
          backgroundColor: AppColors.expense,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }
}
