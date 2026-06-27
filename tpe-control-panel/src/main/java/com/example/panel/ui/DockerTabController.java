package com.example.panel.ui;

import com.example.panel.client.DashboardSnapshot;
import com.example.panel.model.ContainerDto;
import javafx.beans.property.SimpleStringProperty;
import javafx.fxml.FXML;
import javafx.fxml.Initializable;
import javafx.scene.control.*;

import java.net.URL;
import java.util.ResourceBundle;

public class DockerTabController implements Initializable {

    @FXML private TableView<ContainerDto>           containerTable;
    @FXML private TableColumn<ContainerDto, String> colId;
    @FXML private TableColumn<ContainerDto, String> colName;
    @FXML private TableColumn<ContainerDto, String> colImage;
    @FXML private TableColumn<ContainerDto, String> colStatus;
    @FXML private TableColumn<ContainerDto, String> colState;

    @Override
    public void initialize(URL location, ResourceBundle resources) {
        colId.setCellValueFactory(c -> {
            String id = c.getValue().id();
            return new SimpleStringProperty(id != null ? id.substring(0, Math.min(12, id.length())) : "");
        });
        colName.setCellValueFactory(c -> {
            var names = c.getValue().names();
            return new SimpleStringProperty(names != null && !names.isEmpty() ? names.get(0) : "");
        });
        colImage.setCellValueFactory(c  -> new SimpleStringProperty(c.getValue().image()));
        colStatus.setCellValueFactory(c -> new SimpleStringProperty(c.getValue().status()));
        colState.setCellValueFactory(c  -> new SimpleStringProperty(c.getValue().state()));

        containerTable.setPlaceholder(new Label("Waiting for data..."));
    }

    private Runnable refreshCallback;

    public void setRefreshCallback(Runnable r) { this.refreshCallback = r; }

    /** Called from MainController.onSucceeded — runs on the FX thread. */
    public void update(DashboardSnapshot snap) {
        if (snap == null || snap.containers() == null) return;
        containerTable.getItems().setAll(snap.containers());
    }

    @FXML
    private void onRefresh() {
        containerTable.setPlaceholder(new Label("Refreshing..."));
        if (refreshCallback != null) refreshCallback.run();
    }
}
