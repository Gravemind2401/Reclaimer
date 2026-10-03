using Microsoft.Win32;
using System.IO;

namespace Reclaimer.Controls.Editors
{
    public class BrowseFolderEditor : BrowseEditorBase
    {
        protected override void ShowDialog()
        {
            var fsd = new OpenFolderDialog
            {
                InitialDirectory = PropertyItem.Value?.ToString()
            };

            if (fsd.ShowDialog() == true)
                PropertyItem.Value = fsd.FolderName.Replace(Settings.AppBaseDirectory, "." + Path.DirectorySeparatorChar);
        }
    }
}
