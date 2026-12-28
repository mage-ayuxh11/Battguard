function Show-BattGuardToast {
    param([string]$Title, [string]$Message)
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
        $SafeTitle = [System.Security.SecurityElement]::Escape($Title)
        $SafeMsg   = [System.Security.SecurityElement]::Escape($Message)
        $XmlStr = "<toast><visual><binding template='ToastGeneric'><text>$SafeTitle</text><text>$SafeMsg</text></binding></visual></toast>"
        $Xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $Xml.LoadXml($XmlStr)
        $Toast = [Windows.UI.Notifications.ToastNotification]::new($Xml)
        $AppId = "{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show($Toast)
    } catch {
        Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
        [System.Windows.MessageBox]::Show($Message, $Title, "OK", "Warning") | Out-Null
    }
}
