using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Core;

namespace Dodo.Desktop;

internal sealed class TranslationSettingsWindow : Window
{
    internal TranslationSettingsWindow(ITranslationSettings settings)
    {
        Title = "翻译设置";
        DesktopStyle.Dialog(this);
        var workArea = SystemParameters.WorkArea;
        Width = Math.Min(480, workArea.Width);
        MaxHeight = Math.Max(240, workArea.Height - 36);
        SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        AutomationProperties.SetAutomationId(this, "TranslationSettingsWindow");
        var card = DesktopStyle.Card(new TranslationSettingsForm(settings, this));
        card.Margin = new Thickness(16);
        Content = card;
    }
}

internal sealed class TranslationSettingsForm : DockPanel
{
    private readonly ITranslationSettings settings;
    private readonly Window? dialog;
    private readonly ComboBox provider = new() { ItemsSource = new[] { "OpenAI", "DeepSeek" } };
    private readonly TextBox model = new();
    private readonly TextBox target = new();
    private readonly PasswordBox apiKey = new();
    private readonly TextBlock keyHint = DesktopStyle.Label(string.Empty, 13, DesktopStyle.ActionInk);
    private readonly Button changeKey = DesktopStyle.Action("更换密钥", "ChangeTranslationKey");
    private bool replacingKey;
    private readonly TextBlock status = DesktopStyle.Label(string.Empty, 13, DesktopStyle.Ink);
    private readonly Dictionary<string, string> models = new()
    {
        ["OpenAI"] = "gpt-4o-mini",
        ["DeepSeek"] = "deepseek-flash"
    };
    private string? currentProvider;

    internal TranslationSettingsForm(ITranslationSettings settings, Window? dialog = null)
    {
        this.settings = settings;
        this.dialog = dialog;

        Margin = new Thickness(0, 0, dialog is null ? 4 : 12, 0);
        var form = new StackPanel();
        if (dialog is null) form.Children.Add(DesktopStyle.Heading("翻译设置"));
        var description = DesktopStyle.Description("文字翻译只发送原文。图片翻译会在你确认后发送整张贴图。");
        form.Children.Add(description);
        AddField(form, "服务", "TranslationProviderInput", provider);
        AddField(form, "模型", "TranslationModelInput", model);
        AddField(form, "目标语言", "TranslationTargetLanguageInput", target);
        var keyRow = new DockPanel();
        changeKey.MinHeight = 34;
        changeKey.Margin = new Thickness(8, 0, 0, 0);
        changeKey.Padding = new Thickness(10, 0, 10, 0);
        DockPanel.SetDock(changeKey, Dock.Right);
        keyRow.Children.Add(changeKey);
        keyHint.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(keyHint, "TranslationKeyState");
        var keyContent = new Grid();
        keyContent.Children.Add(keyHint);
        keyContent.Children.Add(apiKey);
        keyRow.Children.Add(keyContent);
        AddField(form, "API 密钥", "TranslationApiKeyInput", apiKey, keyRow);
        changeKey.Click += (_, _) =>
        {
            SetKeyMode(saved: true, replace: !replacingKey);
            status.Text = string.Empty;
            if (replacingKey) apiKey.Focus();
        };
        AutomationProperties.SetAutomationId(status, "TranslationSettingsStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        status.VerticalAlignment = VerticalAlignment.Center;
        status.Margin = new Thickness(0, 12, 8, 0);

        var save = DesktopStyle.Action("保存", "SaveTranslationSettingsButton", primary: true);
        save.IsDefault = true;
        save.Click += (_, _) => Save();
        var cancel = DesktopStyle.Action("取消", "CancelTranslationSettingsButton");
        cancel.IsCancel = dialog is not null;
        if (dialog is null) cancel.Click += (_, _) => Load();
        save.Margin = new Thickness(8, 0, 0, 0);
        var commands = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 12, 0, 0)
        };
        commands.Children.Add(cancel);
        commands.Children.Add(save);
        var footer = new DockPanel();
        DockPanel.SetDock(commands, Dock.Right);
        footer.Children.Add(commands);
        footer.Children.Add(status);
        var divider = new Border { BorderThickness = new Thickness(0, 1, 0, 0), BorderBrush = DesktopStyle.Line,
            Margin = new Thickness(0, 16, 0, 0), Child = footer };
        DockPanel.SetDock(divider, Dock.Bottom);
        Children.Add(divider);
        Children.Add(dialog is null ? form : new ScrollViewer
        {
            Content = form,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        });

        provider.SelectionChanged += (_, _) => ChangeProvider();
        void ClearConfirmation()
        {
            if (status.Text == "设置已更新") status.Text = string.Empty;
        }
        model.TextChanged += (_, _) => ClearConfirmation();
        target.TextChanged += (_, _) => ClearConfirmation();
        apiKey.PasswordChanged += (_, _) => ClearConfirmation();
        Unloaded += (_, _) => apiKey.Clear();
        if (dialog is not null) dialog.Closed += (_, _) => apiKey.Clear();
        Load();
    }

    private static void AddField(Panel form, string title, string id, Control control, FrameworkElement? field = null)
    {
        var row = new DockPanel { Margin = new Thickness(0, 12, 0, 0) };
        var label = DesktopStyle.Label(title, 14, DesktopStyle.Ink);
        label.VerticalAlignment = VerticalAlignment.Center;
        label.Width = 96;
        row.Children.Add(label);
        row.SizeChanged += (_, e) =>
        {
            if (!e.WidthChanged) return;
            bool narrow = e.NewSize.Width < 320;
            DockPanel.SetDock(label, narrow ? Dock.Top : Dock.Left);
            label.Width = narrow ? double.NaN : 96;
            label.Margin = new Thickness(0, 0, 0, narrow ? 5 : 0);
        };
        DesktopStyle.Field(control);
        control.MinHeight = 36;
        control.VerticalContentAlignment = VerticalAlignment.Center;
        if (control is TextBox) control.Padding = new Thickness(10, 6, 10, 6);
        AutomationProperties.SetAutomationId(control, id);
        AutomationProperties.SetName(control, title);
        row.Children.Add(field ?? control);
        form.Children.Add(row);
    }

    private void SetKeyMode(bool saved, bool replace = false)
    {
        apiKey.Clear();
        replacingKey = replace;
        bool showSaved = saved && !replace;
        keyHint.Text = "已保存";
        keyHint.Visibility = showSaved ? Visibility.Visible : Visibility.Collapsed;
        apiKey.Visibility = showSaved ? Visibility.Collapsed : Visibility.Visible;
        changeKey.Visibility = saved ? Visibility.Visible : Visibility.Collapsed;
        changeKey.Content = replace ? "取消更换" : "更换密钥";
    }

    private void Load()
    {
        currentProvider = null;
        models["OpenAI"] = "gpt-4o-mini";
        models["DeepSeek"] = "deepseek-flash";
        provider.SelectedIndex = -1;
        target.Clear();
        apiKey.Clear();
        status.Text = string.Empty;
        bool loadFailed = false;
        try
        {
            var profile = settings.Load();
            if (models.ContainsKey(profile.Provider))
            {
                models[profile.Provider] = profile.Model;
                provider.SelectedItem = profile.Provider;
            }
            target.Text = profile.TargetLanguage;
        }
        catch (Exception)
        {
            loadFailed = true;
        }

        if (provider.SelectedItem is null)
        {
            provider.SelectedIndex = 0;
        }
        if (string.IsNullOrWhiteSpace(target.Text))
        {
            target.Text = "简体中文";
        }
        if (loadFailed) status.Text = "无法读取翻译设置，请检查后重试。";
    }

    private void ChangeProvider()
    {
        if (provider.SelectedItem is not string selected)
        {
            return;
        }

        if (currentProvider is not null)
        {
            models[currentProvider] = model.Text;
        }
        currentProvider = selected;
        model.Text = models[selected];
        status.Text = string.Empty;
        try
        {
            SetKeyMode(settings.HasKey(selected));
        }
        catch (Exception)
        {
            SetKeyMode(false);
            status.Text = "无法读取密钥状态。";
        }
    }

    private void Save()
    {
        var modelName = model.Text.Trim();
        var language = target.Text.Trim();
        if (currentProvider is null || modelName.Length == 0 || language.Length == 0)
        {
            status.Text = "请选择服务并填写模型和目标语言。";
            return;
        }

        try
        {
            var password = apiKey.Visibility == Visibility.Visible ? apiKey.Password : string.Empty;
            if (replacingKey && string.IsNullOrWhiteSpace(password))
            {
                status.Text = "请输入新密钥或取消更换。";
                apiKey.Focus();
                return;
            }
            settings.Save(new TranslationProfile(currentProvider, modelName, language),
                string.IsNullOrWhiteSpace(password) ? string.Empty : password);
        }
        catch (Exception)
        {
            status.Text = "无法保存翻译设置，请重试。";
            return;
        }

        apiKey.Clear();
        if (dialog is not null)
        {
            dialog.DialogResult = true;
            return;
        }
        Load();
        if (status.Text.Length == 0) status.Text = "设置已更新";
    }
}
