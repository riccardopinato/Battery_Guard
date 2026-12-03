import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Product-scoped, offline-only privacy information.
/// Does not publish a privacy policy or assert Play Data safety approval.
class FactoryLegalInformationTile extends StatelessWidget {
  const FactoryLegalInformationTile({super.key});

  static const String supportUrl =
      'https://github.com/riccardopinato/Battery_Guard/issues/new';

  static const Map<String, List<String>> _copy = <String, List<String>>{
    'en': <String>[
      'Privacy, data and support',
      'Read an offline technical overview; official policy verification is pending.',
      'About the data',
      'Battery and charging measurements, charging history, Health Lab estimates and preferences are processed locally. The free app uses Google Mobile Ads and consent where required. Pro uses Google Play purchase services. An optional, user-triggered device-spec lookup can send device model details to external providers.',
      'This is a technical overview, not the final legally reviewed Privacy Policy or Google Play Data safety statement.',
      'Get support',
      'GitHub Issues are public and might require a GitHub account. Do not share personal information, diagnostics or payment details publicly.',
      'Copy support link',
      'Support link copied',
      'Close',
    ],
    'it': <String>[
      'Privacy, dati e assistenza',
      'Consulta un riepilogo tecnico offline; l’informativa ufficiale è ancora da verificare.',
      'Come vengono usati i dati',
      'Misure e storico di ricarica, stime Health Lab e preferenze sono elaborati localmente. La versione gratuita usa Google Mobile Ads e il consenso dove richiesto. Pro utilizza Google Play per gli acquisti. La ricerca facoltativa delle specifiche, attivata dall’utente, può inviare il modello del dispositivo a fornitori esterni.',
      'Riepilogo tecnico, non informativa legale definitiva né dichiarazione Data safety di Google Play.',
      'Assistenza',
      'Le segnalazioni GitHub sono pubbliche e potrebbero richiedere un account. Non condividere dati personali, diagnostici o pagamenti.',
      'Copia link assistenza',
      'Link assistenza copiato',
      'Chiudi',
    ],
    'es': <String>[
      'Privacidad, datos y ayuda',
      'Resumen técnico sin conexión; la política oficial aún debe verificarse.',
      'Uso de los datos',
      'Las mediciones de batería, el historial y los ajustes se procesan localmente. La versión gratuita usa anuncios Google y consentimiento cuando corresponde; Pro usa Google Play. La búsqueda opcional de especificaciones puede enviar el modelo del dispositivo a proveedores externos si el usuario la solicita.',
      'Resumen técnico, no política de privacidad definitiva ni declaración Data safety de Google Play.',
      'Asistencia',
      'Las incidencias de GitHub son públicas y pueden requerir una cuenta. No compartas información privada o de pagos.',
      'Copiar enlace de ayuda',
      'Enlace copiado',
      'Cerrar',
    ],
    'fr': <String>[
      'Confidentialité, données et aide',
      'Résumé technique hors ligne ; la politique officielle reste à valider.',
      'Utilisation des données',
      'Les mesures de batterie, l’historique et les réglages sont traités localement. La version gratuite utilise Google Ads et le consentement si requis ; Pro utilise Google Play. La recherche facultative de caractéristiques peut communiquer le modèle du téléphone à des prestataires externes sur demande.',
      'Résumé technique, ni politique juridique définitive ni déclaration Data safety Google Play.',
      'Assistance',
      'Les demandes GitHub sont publiques et peuvent nécessiter un compte. Ne partagez pas de données privées ou de paiement.',
      'Copier le lien d’assistance',
      'Lien copié',
      'Fermer',
    ],
    'de': <String>[
      'Datenschutz, Daten und Hilfe',
      'Offline-Überblick; die endgültige Datenschutzerklärung ist noch zu prüfen.',
      'Datennutzung',
      'Akkumessungen, Ladeverlauf und Einstellungen werden lokal verarbeitet. Die Gratisversion verwendet Google-Werbung mit nötiger Einwilligung; Pro nutzt Google Play. Eine optionale Gerätesuche kann das Gerätemodell auf Wunsch an externe Anbieter senden.',
      'Technische Übersicht, keine endgültige Datenschutzerklärung oder Google Play Data-Safety-Angabe.',
      'Hilfe',
      'GitHub-Issues sind öffentlich und erfordern möglicherweise ein Konto. Keine privaten Daten oder Zahlungsdaten teilen.',
      'Hilfelink kopieren',
      'Link kopiert',
      'Schließen',
    ],
    'pt': <String>[
      'Privacidade, dados e suporte',
      'Resumo técnico offline; a política oficial ainda precisa de validação.',
      'Uso dos dados',
      'Medições da bateria, histórico e preferências são processados localmente. A versão gratuita usa anúncios Google e consentimento quando necessário; Pro utiliza Google Play. A consulta opcional de especificações pode enviar o modelo do aparelho a fornecedores externos quando solicitada.',
      'Resumo técnico, não a Política de Privacidade legal final nem declaração Data safety do Google Play.',
      'Suporte',
      'GitHub Issues são públicos e podem exigir uma conta. Não compartilhe dados pessoais ou de pagamento.',
      'Copiar link de suporte',
      'Link copiado',
      'Fechar',
    ],
  };

  @override
  Widget build(BuildContext context) {
    final String language = Localizations.localeOf(context).languageCode;
    final List<String> copy = _copy[language] ?? _copy['en']!;
    return ListTile(
      leading: const Icon(Icons.policy_outlined),
      title: Text(copy[0]),
      subtitle: Text(copy[1]),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: Text(copy[2]),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(copy[3]),
                const SizedBox(height: 12),
                Text(copy[4], style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 18),
                Text(copy[5], style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(copy[6]),
                const SizedBox(height: 8),
                const SelectableText(supportUrl),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(text: supportUrl),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(copy[8])),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_outlined),
                  label: Text(copy[7]),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(copy[9]),
            ),
          ],
        ),
      ),
    );
  }
}
