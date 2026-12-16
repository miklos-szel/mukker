using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using Mukker.Core;

namespace Mukker.App.Clipboard;

/// <summary>Shared by the tray and Settings. Escape and closing the window both cancel.</summary>
internal static class ClearHistoryDialog
{
    private static bool _showing;

    public static async Task Show(AppHost host, Window? owner = null)
    {
        if (_showing) return;
        _showing = true;
        try
        {
            var settings = host.Settings.Current.Clipboard;
            var directory = settings.ForeverHistoryDirectory ?? AppPaths.DefaultForeverHistoryDirectory;
            var body = new StackPanel { Margin = new Thickness(18) };
            var window = new Window
            {
                Title = "Clear History", Owner = owner, Width = 430, SizeToContent = SizeToContent.Height,
                ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, Content = body,
                WindowStartupLocation = owner == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner
            };
            body.Children.Add(new TextBlock
            {
                Text = "Remove all unpinned items? Pinned items and existing archives stay." +
                       (settings.ForeverHistoryEnabled ? $"\n\nArchiving saves plain text files in {directory}." : ""),
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 10)
            });
            string? archive = null;
            void AddChoice(string title, string? folder)
            {
                var button = new Button { Content = title, Margin = new Thickness(0, 4, 0, 0) };
                button.Click += (_, _) => { archive = folder; window.DialogResult = true; };
                body.Children.Add(button);
            }
            if (settings.ForeverHistoryEnabled) AddChoice("Archive Text and Clear", directory);
            AddChoice(settings.ForeverHistoryEnabled ? "Clear Without Archiving" : "Clear Unpinned Items", null);
            var cancel = new Button { Content = "Cancel", IsCancel = true, IsDefault = true, Margin = new Thickness(0, 4, 0, 0) };
            body.Children.Add(cancel);
            window.Loaded += (_, _) => cancel.Focus();
            if (window.ShowDialog() == true) await host.Monitor.ClearAsync(archive);
        }
        catch (System.Exception e)
        {
            MessageBox.Show(e.Message, "Couldn’t clear history", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
        finally { _showing = false; }
    }
}
