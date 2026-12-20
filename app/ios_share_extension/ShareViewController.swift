// Extension de partage iOS : « Partager » → TeleInk depuis l'appli Photos.
// Les photos sont transmises à l'appli TeleInk, qui s'ouvre aussitôt
// sur l'écran de choix des cadres.
import receive_sharing_intent

class ShareViewController: RSIShareViewController {
    // Pas de fenêtre intermédiaire : on bascule directement dans TeleInk.
    override func shouldAutoRedirect() -> Bool {
        return true
    }
}
