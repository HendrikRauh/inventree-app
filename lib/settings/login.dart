import "package:flutter/material.dart";
import "package:flutter_tabler_icons/flutter_tabler_icons.dart";

import "package:inventree/api.dart";
import "package:inventree/app_colors.dart";
import "package:inventree/auth/auth_manager.dart";
import "package:inventree/auth/auth_method.dart";
import "package:inventree/auth/auth_result.dart";
import "package:inventree/l10.dart";
import "package:inventree/settings/login_mfa.dart";
import "package:inventree/user_profile.dart";
import "package:inventree/widget/dialogs.dart";
import "package:inventree/widget/progress.dart";

/*
 * Methods which can be used to log in to the server
 *
 * - credentials: Username (or email) and password, via the allauth session API
 * - token: An existing API token, issued via the web interface
 */
enum LoginMethod { credentials, token }

/*
 * Act on the result of an authentication step (login, MFA, etc).
 * Shared between the login and MFA screens.
 *
 * - Authenticated: connect to the server and return to the home screen
 * - MFA required: open the MFA screen
 * - Otherwise: report the error via [onError]
 */
Future<void> handleAuthResult(
  BuildContext context,
  UserProfile profile,
  AuthResult result,
  void Function(String) onError,
) async {
  switch (result.status) {
    case AuthStatus.authenticated:
      // Connect using the new session, then return directly to the home screen
      await InvenTreeAPI().connectToServer(profile);

      hideLoadingOverlay();

      if (context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    case AuthStatus.flowPending:
      hideLoadingOverlay();

      final AuthFlow flow = result.pendingFlow!;

      if (flow.isSupportedMfa) {
        if (context.mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => InvenTreeMfaWidget(profile, flow),
            ),
          );
        }
      } else if (flow.id == FLOW_MFA_AUTHENTICATE) {
        onError(L10().mfaUnsupported);
      } else {
        onError("${L10().authFlowUnsupported} (${flow.id})");
      }
    case AuthStatus.failed:
      hideLoadingOverlay();

      String err = result.errorMessage;

      if (err.isEmpty && result.statusCode >= 0) {
        err = statusCodeToString(result.statusCode);
      }

      onError(err);
  }
}

class InvenTreeLoginWidget extends StatefulWidget {
  const InvenTreeLoginWidget(this.profile) : super();

  final UserProfile profile;

  @override
  _InvenTreeLoginState createState() => _InvenTreeLoginState();
}

class _InvenTreeLoginState extends State<InvenTreeLoginWidget> {
  final formKey = GlobalKey<FormState>();

  String username = "";
  String password = "";
  String token = "";

  bool _obscured = true;

  LoginMethod _method = LoginMethod.credentials;

  String error = "";

  // Attempt login
  Future<void> _doLogin(BuildContext context) async {
    // Save form
    formKey.currentState?.save();

    bool valid = formKey.currentState?.validate() ?? false;

    if (!valid) {
      return;
    }

    // Dismiss the keyboard
    FocusScopeNode currentFocus = FocusScope.of(context);

    if (!currentFocus.hasPrimaryFocus) {
      currentFocus.unfocus();
    }

    showLoadingOverlay();

    if (_method == LoginMethod.token) {
      await _doTokenLogin(context);
      return;
    }

    setState(() {
      error = "";
    });

    final AuthResult result = await InvenTreeAuth().beginLogin(
      widget.profile,
      PasswordAuthMethod(username, password),
    );

    if (!context.mounted) {
      hideLoadingOverlay();
      return;
    }

    await handleAuthResult(context, widget.profile, result, (String err) {
      if (mounted) {
        setState(() {
          error = err;
        });
      }
    });
  }

  /*
   * Log in using an existing API token.
   *
   * The token is validated against the server first, so that an invalid token
   * is reported on this screen rather than opening the login screen again.
   */
  Future<void> _doTokenLogin(BuildContext context) async {
    final APIResponse response = await InvenTreeAPI().checkToken(
      widget.profile,
      token,
      showDialog: false,
    );

    if (!context.mounted) {
      hideLoadingOverlay();
      return;
    }

    if (!response.successful()) {
      hideLoadingOverlay();

      setState(() {
        error = _tokenErrorMessage(response);
      });

      return;
    }

    final bool connected = await InvenTreeAPI().connectToServer(widget.profile);

    hideLoadingOverlay();

    if (!context.mounted) {
      return;
    }

    if (connected) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (mounted) {
      setState(() {
        error = L10().serverNotConnected;
      });
    }
  }

  String _tokenErrorMessage(APIResponse response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      return L10().invalidToken;
    } else if (response.statusCode > 0) {
      return statusCodeToString(response.statusCode);
    }

    return L10().invalidToken;
  }

  @override
  Widget build(BuildContext context) {
    List<Widget> before = [
      ListTile(
        title: Text(L10().loginEnter),
        subtitle: Text(L10().loginEnterDetails),
        leading: Icon(TablerIcons.user_check),
      ),
      ListTile(
        title: Text(L10().server),
        subtitle: Text(widget.profile.server),
        leading: Icon(TablerIcons.server),
      ),
      if (Uri.tryParse(widget.profile.server)?.scheme == "http")
        ListTile(
          title: Text(
            L10().insecureConnection,
            style: TextStyle(color: COLOR_WARNING),
          ),
          subtitle: Text(L10().insecureConnectionDetail),
          leading: Icon(TablerIcons.lock_open, color: COLOR_WARNING),
        ),
      Divider(),
    ];

    List<Widget> after = [];

    if (error.isNotEmpty) {
      after.add(Divider());
      after.add(
        ListTile(
          leading: Icon(TablerIcons.exclamation_circle, color: COLOR_DANGER),
          title: Text(L10().error, style: TextStyle(color: COLOR_DANGER)),
          subtitle: Text(error, style: TextStyle(color: COLOR_DANGER)),
        ),
      );
    }

    final bool credentials = _method == LoginMethod.credentials;

    return Scaffold(
      appBar: AppBar(title: Text(L10().login)),
      body: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...before,
              DropdownButtonFormField<LoginMethod>(
                key: ValueKey("input-login-method"),
                initialValue: _method,
                decoration: InputDecoration(
                  labelText: L10().loginMethod,
                  labelStyle: TextStyle(fontWeight: FontWeight.bold),
                ),
                items: [
                  DropdownMenuItem(
                    child: Text(L10().usernameAndPassword),
                    value: LoginMethod.credentials,
                  ),
                  DropdownMenuItem(
                    child: Text(L10().token),
                    value: LoginMethod.token,
                  ),
                ],
                onChanged: (val) {
                  setState(() {
                    _method = val ?? LoginMethod.credentials;
                    error = "";
                  });
                },
              ),
              if (credentials) ...[
                TextFormField(
                  key: ValueKey("input-username"),
                  decoration: InputDecoration(
                    labelText: L10().username,
                    labelStyle: TextStyle(fontWeight: FontWeight.bold),
                    hintText: L10().enterUsername,
                  ),
                  initialValue: widget.profile.username,
                  autofocus: widget.profile.username.isEmpty,
                  autocorrect: false,
                  keyboardType: TextInputType.text,
                  autofillHints: [AutofillHints.username],
                  onSaved: (value) {
                    username = value?.trim() ?? "";
                  },
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return L10().usernameEmpty;
                    }

                    return null;
                  },
                ),
                TextFormField(
                  key: ValueKey("input-password"),
                  decoration: InputDecoration(
                    labelText: L10().password,
                    labelStyle: TextStyle(fontWeight: FontWeight.bold),
                    hintText: L10().enterPassword,
                    suffixIcon: IconButton(
                      icon: _obscured
                          ? Icon(TablerIcons.eye)
                          : Icon(TablerIcons.eye_off),
                      onPressed: () {
                        setState(() {
                          _obscured = !_obscured;
                        });
                      },
                    ),
                  ),
                  initialValue: "",
                  autofocus: widget.profile.username.isNotEmpty,
                  keyboardType: TextInputType.visiblePassword,
                  autofillHints: [AutofillHints.password],
                  obscureText: _obscured,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (value) {
                    _doLogin(context);
                  },
                  onSaved: (value) {
                    // Do not trim - whitespace is a valid password character
                    password = value ?? "";
                  },
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return L10().passwordEmpty;
                    }

                    return null;
                  },
                ),
              ] else ...[
                TextFormField(
                  key: ValueKey("input-token"),
                  decoration: InputDecoration(
                    labelText: L10().token,
                    labelStyle: TextStyle(fontWeight: FontWeight.bold),
                    hintText: L10().enterToken,
                    suffixIcon: IconButton(
                      icon: _obscured
                          ? Icon(TablerIcons.eye)
                          : Icon(TablerIcons.eye_off),
                      onPressed: () {
                        setState(() {
                          _obscured = !_obscured;
                        });
                      },
                    ),
                  ),
                  initialValue: "",
                  autofocus: true,
                  keyboardType: TextInputType.visiblePassword,
                  obscureText: _obscured,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (value) {
                    _doLogin(context);
                  },
                  onSaved: (value) {
                    token = value?.trim() ?? "";
                  },
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return L10().tokenEmpty;
                    }

                    return null;
                  },
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: COLOR_SUCCESS,
                    foregroundColor: Colors.black87,
                    textStyle: Theme.of(context).textTheme.titleMedium,
                  ),
                  icon: Icon(TablerIcons.login),
                  label: Text(L10().login),
                  onPressed: () async {
                    _doLogin(context);
                  },
                ),
              ),
              ...after,
            ],
          ),
          padding: EdgeInsets.all(16),
        ),
      ),
    );
  }
}
